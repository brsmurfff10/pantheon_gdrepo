-- AI bots: champions played by the server, for VS AI (port of the Godot build's bot_service.gd, itself a port
-- of the original Roblox BotService).
--
-- A bot is an ordinary combatant with a champion kit: a non-player character Model (SummonService body with a
-- figure, registered with wounds), driven by the server. It plays fair: it presses its slots through
-- AbilityService.BotRequest (the same checks as a player: cooldowns, crowd control, cast times, late aim via
-- BotRelease), moves at the speed its statuses allow (the MoveSpeed attribute CharacterStateService keeps), and
-- sees the world `Reaction` seconds late (it reads positions from LagCompensation's history) with imperfect
-- aim. Config.Bots.Difficulties sets those numbers.
--
-- Each champion has a playbook: one intent per slot (Attack, Poke, Engage, Escape, Counter, Heal, Cleanse,
-- Peel, Area, SelfArea, SelfShield, AllyShield, TeamShield, Barrier, or a Custom plan). Every Think the bot
-- picks the first intent whose moment has come, by priority: defend itself, keep allies alive, peel, area and
-- ultimate plays, engage, poke, then its basic attack. Movement follows its Lane: melee dive their target,
-- ranged keep their distance and kite melee, healers stay behind allies and within heal range of the most
-- hurt one. Everyone strafes, steps out of incoming projectiles and warned areas (BotIntel), steers round
-- walls and stays inside the arena.
-- Dashes are driven by the server's handlers (AbilityHandlers moves a body that has no client).
-- Arena events: melee and ranged go for the centre orb when it is clearly nearer than any enemy, and everyone
-- steers inside the storm's safe circle (where it will be in a moment).
-- Team cohesion (BotService.CohesionEnabled; Config.Bots.Cohesion): bots keep within a leash of their anchor
-- (melee and ranged: the healer; the healer: the allies' centroid), a melee bot in contact may fight a little
-- further out; bots regroup when outnumbered nearby or hurt with enemies round them, peel enemies off their
-- healer, and don't chase far from support when hurt. Now and then (Difficulty.Rogue) a melee or ranged bot
-- goes rogue for a few seconds, a dive onto the enemy backline or a flank, then regroups.
-- Line of sight (BotService.LosChecksEnabled): a projectile is only fired when a sweep as wide as the shot
-- reaches the aimed point past walls, pillars, cover and raised ability walls (a wind-up whose aim is walled
-- off by its release is cancelled, cooldown refunded); shooters prefer enemies they can hit, and strafe round
-- the cover (closing in a little) while their target is walled off. Lobbed abilities land on the point
-- regardless and are not checked.
--
-- Public API (what MatchService uses; Godot names in brackets):
--   BotService.PickChampion(lane, taken?) -> championId                [pick_champion]
--   BotService.Spawn(name, teamId, championId, difficulty, position, facing) -> Model   [spawn]
--   BotService.SpawnBot(...)  same as Spawn
--   BotService.Remove(model)   stop driving a bot (call before despawning it)        [remove]
--   BotService.Despawn(model)  Remove + SummonService.Despawn (the Godot server.despawn)
--   BotService.IsBot(model), BotService.Describe(model), BotService.BotList()       [is_bot, describe, bot_list]
--   BotService.Tick(dt)        one frame for every bot; runs from RunService.Heartbeat once Start() ran or the
--                              first bot spawned, so the match never has to call it          [tick]
--   BotService.Start()         connects the Heartbeat (idempotent)
--   BotService.Rng             the Random the bots roll with (match flow picks lanes with it) [rng]
--   BotService.CohesionEnabled, BotService.LosChecksEnabled, BotService.HealListeners   (tests)
-- BotIntel.Clear() is the Godot server.bot_intel.clear() the match calls between rounds.
--
-- Champion services (Services/Champions/<X>Service) and shared logic (Shared/Champions/<X>Logic) are written
-- separately; they are required lazily and every call is guarded, so a missing one only blunts that
-- champion's playbook.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local Loadout = require(ReplicatedStorage.Shared.Loadout)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local Geometry = require(ReplicatedStorage.Shared.Util.Geometry)
local CombatService = require(script.Parent.CombatService)
local CharacterStateService = require(script.Parent.CharacterStateService)
local AbilityService = require(script.Parent.AbilityService)
local CooldownService = require(script.Parent.CooldownService)
local LagCompensation = require(script.Parent.LagCompensation)
local ProjectileService = require(script.Parent.ProjectileService)
local RodService = require(script.Parent.RodService)
local SummonService = require(script.Parent.SummonService)
local BotIntel = require(script.Parent.BotIntel)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent

local BotService = {}

-- Crowd control worth cleansing off an ally.
local CLEANSE_WORTHY = { "Stunned", "Rooted", "Snared", "Petrified", "Silenced", "Crystallizing", "Poisoned", "Burning" }
-- Statuses that make an enemy a soft target (combo it).
local DISABLED = { "Stunned", "Rooted", "Snared", "Petrified", "Slowed" }
-- Statuses during which nothing can be pressed (a counter stance or smoke form runs its course).
local LOCKED = { "Stunned", "Petrified", "Gilded", "Preparing", "Countering", "Phased", "Charmed" }

-- Playbooks: one intent per slot. Range is how far the target may be; MinRange how close.
local PLAYBOOKS = {
	Vex = {
		Primary = { Use = "Attack", Range = 48.0 },
		Secondary = { Use = "Poke", Range = 41.0 },
		Q = { Use = "Counter" },
		E = { Use = "Peel", Range = 36.0 },
		R = { Use = "Area", Range = 36.0, Radius = 8.0 },
		Space = { Use = "Escape", Below = 0.4 },
	},
	Bront = {
		Primary = { Use = "Attack", Range = 6.5 },
		Secondary = { Use = "Poke", Range = 29.0, MinRange = 6.0 },
		Q = { Use = "Counter", Projectiles = true },
		E = { Use = "Engage", Range = 23.0, MinRange = 6.0 },
		R = { Use = "TeamShield", Radius = 12.0 },
		Space = { Use = "Engage", Range = 23.0, MinRange = 9.0 },
	},
	Nyx = {
		Primary = { Use = "Attack", Range = 5.5 },
		Secondary = { Use = "Poke", Range = 37.0 },
		Q = { Use = "Counter" },
		E = { Use = "Engage", Range = 32.0, MinRange = 8.0 },
		R = { Use = "SelfArea", Radius = 10.0 },
		Space = { Use = "Escape", Below = 0.35 },
	},
	Liora = {
		Primary = { Use = "Attack", Range = 40.0 },
		Secondary = { Use = "Heal", Range = 28.0, Below = 0.85 },
		Q = { Use = "Cleanse", Range = 24.0 },
		E = { Use = "Peel", Range = 27.0 },
		R = { Use = "AllyShield", Below = 0.6, Range = 500.0 }, -- Sanctuary reaches any distance
		Space = { Use = "Escape", Below = 0.6 },
	},
	Korrin = {
		Primary = { Use = "Attack", Range = 5.0 },
		Secondary = { Use = "Area", Range = 6.0, Radius = 4.8 },
		Q = { Use = "Counter" },
		E = { Use = "Poke", Range = 22.0, MinRange = 7.0 },
		R = { Use = "SelfArea", Radius = 6.5, Targets = 2 },
		Space = { Use = "Engage", Range = 40.0, MinRange = 10.0 },
	},
	Thessa = {
		Primary = { Use = "Attack", Range = 36.0 },
		Secondary = { Use = "Poke", Range = 28.0 },
		Q = { Use = "Barrier" },
		E = { Use = "Custom", Plan = "Rod" },
		R = { Use = "Custom", Plan = "Storm" },
		Space = { Use = "Escape", Below = 0.5 },
	},
	Maren = {
		Primary = { Use = "Custom", Plan = "TideOrb" },
		Secondary = { Use = "Poke", Range = 13.0 },
		Q = { Use = "Barrier", Range = 20.0 },
		E = { Use = "Peel", Range = 21.0 },
		R = { Use = "SelfArea", Radius = 8.0, Targets = 2, Cleanses = true },
		Space = { Use = "Escape", Below = 0.5 },
	},
	Mammon = {
		Primary = { Use = "Attack", Range = 6.2 },
		Secondary = { Use = "Custom", Plan = "Gamble", Range = 24.0 },
		Q = { Use = "SelfShield", Below = 0.35, Near = 6.0 },
		E = { Use = "Area", Range = 23.0, Radius = 4.4 },
		R = { Use = "SelfArea", Radius = 7.0, Targets = 1 },
		Space = { Use = "Engage", Range = 12.0, MinRange = 5.0 },
	},
	Plutus = {
		Primary = { Use = "Attack", Range = 5.8 },
		Secondary = { Use = "Poke", Range = 21.0 },
		Q = { Use = "Custom", Plan = "Ring" },
		E = { Use = "SelfArea", Radius = 5.0, Targets = 1 },
		R = { Use = "Poke", Range = 13.0 },
		Space = { Use = "Custom", Plan = "Burrow" },
	},
	-- Priority overrides PRIORITY for a plan: her beam is the fallback, kept up between thinks (keepRay)
	Ostra = {
		Primary = { Use = "Custom", Plan = "Ray", Priority = 14 },
		Secondary = { Use = "Custom", Plan = "Bloom", Range = 24.0, Priority = 9 },
		Q = { Use = "Custom", Plan = "Link", Range = 28.0, Priority = 6 },
		E = { Use = "Custom", Plan = "Daybreak", Range = 10.0, Priority = 8 },
		R = { Use = "Custom", Plan = "Sunrise", Range = 28.0, Below = 0.4, Priority = 3 },
		Space = { Use = "Custom", Plan = "Sunstep", Below = 0.45, Priority = 2 },
	},
	-- Ariadne lays her web first (spindles between her and the fight), springs it, and keeps the needle going
	Ariadne = {
		Primary = { Use = "Attack", Range = 46.0 },
		Secondary = { Use = "Custom", Plan = "Spindle", Range = 19.0, Priority = 10 },
		Q = { Use = "Custom", Plan = "Snap", Priority = 4 },
		E = { Use = "Custom", Plan = "Reel", Range = 20.0, Priority = 8 },
		R = { Use = "Custom", Plan = "Labyrinth", Radius = 8.0, Priority = 5 },
		Space = { Use = "Custom", Plan = "Swing", Below = 0.5, Priority = 2 },
	},
	-- Oren sticks to a target painting strokes, seals at 3 (or for the kill), parries wind-ups, lunges in and
	-- snaps back out when hurt (orenRecast), and draws his Final on a crowd or a weak target
	Oren = {
		Primary = { Use = "Attack", Range = 6.0 },
		Secondary = { Use = "Custom", Plan = "Riposte", Priority = 1 },
		Q = { Use = "Custom", Plan = "InkLunge", Range = 9.0, MinRange = 3.5, Priority = 9 },
		E = { Use = "Custom", Plan = "Seal", Priority = 4 },
		R = { Use = "Custom", Plan = "Final", Range = 12.0, Priority = 5 },
		Space = { Use = "Custom", Plan = "InkStep", Below = 0.35, Priority = 2 },
	},
	-- Khepri holds the front by his allies: walls a diver off the backline (or a shooter's lane onto a low ally),
	-- shells up when he or the allies by him are focused, sinks clumps, rolls through a line of enemies (or onto a
	-- diver to peel), and surges into an enemy healer or diver to carry them off
	Khepri = {
		Primary = { Use = "Attack", Range = 7.0 },
		Secondary = { Use = "Custom", Plan = "Sandwall", Range = 18.0, Priority = 4 },
		Q = { Use = "Custom", Plan = "DuneShell", Priority = 3 },
		E = { Use = "Area", Range = 20.0, Radius = 5.0 },
		R = { Use = "Custom", Plan = "RollingSun", Range = 18.0, Priority = 6 },
		Space = { Use = "Custom", Plan = "SandSurge", Priority = 7 },
	},
	-- Skadi charges her javelin from range (taps it when pressed or primed), steps back from divers on her ice, sets
	-- her owl by the fight, shatters a shard on clumps, glides out when hurt, and calls the blizzard on a clump (or a
	-- frozen one)
	Skadi = {
		Primary = { Use = "Custom", Plan = "Javelin", Range = 44.0, Priority = 14 },
		Secondary = { Use = "Area", Range = 21.0, Radius = 4.0 },
		Q = { Use = "Custom", Plan = "Sentinel", Range = 15.0, Priority = 8 },
		E = { Use = "Custom", Plan = "Avalanche", Priority = 2 },
		R = { Use = "Custom", Plan = "Fimbul", Range = 22.0, Radius = 7.0, Priority = 5 },
		Space = { Use = "Custom", Plan = "Glide", Below = 0.45, Priority = 3 },
	},
	-- Lyra keeps her allies inside her Chorus, lifts the melee ally who engages with Crescendo, strikes Discord on
	-- divers, swaps a trapped or dying ally out with Waltz (or waltzes off when dived), calls the Grand Finale on a
	-- teamfight or when two of them are low, and bounces notes off enemies next to hurt allies. She leans her casts
	-- onto her Tempo beat (Difficulty.Beat: press holds the press up to a beat)
	Lyra = {
		Primary = { Use = "Custom", Plan = "NoteShot", Range = 32.0, Priority = 14 },
		Secondary = { Use = "Custom", Plan = "Chorus", Priority = 6 },
		Q = { Use = "Custom", Plan = "Crescendo", Range = 24.0, Priority = 9 },
		E = { Use = "Custom", Plan = "Discord", Range = 8.0, Priority = 7 },
		R = { Use = "Custom", Plan = "Finale", Radius = 14.0, Priority = 4 },
		Space = { Use = "Custom", Plan = "Waltz", Below = 0.4, Priority = 2 },
	},
	-- Tamamo pelts wisps from range, hangs lanterns on a close target, sends a Mirror Fox off when an enemy closes
	-- in, charms a diver (or a weak target) into her fire, swaps with the clone (or hops) to escape, and raises the
	-- Shrine Gates on a lined-up pair or a close target, then runs down them for the tails. She keeps 5 tails for
	-- the gates while R is ready (tailsOk)
	Tamamo = {
		Primary = { Use = "Attack", Range = 38.0 },
		Secondary = { Use = "Custom", Plan = "KitsuneBi", Range = 14.0, Priority = 9 },
		Q = { Use = "Custom", Plan = "MirrorFox", Range = 14.0, Priority = 7 },
		E = { Use = "Custom", Plan = "FoxMask", Range = 18.0, Priority = 6 },
		R = { Use = "Custom", Plan = "ShrineGates", Priority = 5 },
		Space = { Use = "Custom", Plan = "SwapStep", Below = 0.45, Priority = 2 },
	},
}

-- Which intents a bot considers first (lower first).
local PRIORITY = {
	Counter = 1, Escape = 2, SelfShield = 3, AllyShield = 3, Barrier = 4, Heal = 5, Cleanse = 6, TeamShield = 7,
	Peel = 8, SelfArea = 9, Area = 10, Custom = 11, Engage = 12, Poke = 13, Attack = 14,
}

local HEAL_LEAD_CAP = 5.0 -- studs: the most a heal aimed at an ally is led ahead of where they are seen
local FORWARD = Vector3.new(0, 0, -1)
local EMPTY = table.freeze({})
local INF = math.huge

local rng = Random.new()
BotService.Rng = rng
BotService.CohesionEnabled = true -- team cohesion, regrouping, peeling for the healer and going rogue (tests can turn it off)
BotService.LosChecksEnabled = true -- hold projectiles that walls would stop, retarget and strafe for sight (tests can turn it off)
-- Test instrumentation: functions(caster, abilityId, intended, intendedHealth) called each time a bot's heal
-- ability goes out at someone (intended: the ally it means to heal, or nil when it aims at an enemy).
BotService.HealListeners = {} :: { (Model, string, Model?, number) -> () }

-- A bot's mind (the Godot Bot class). Keyed by its Model.
local bots: { [Model]: any } = {}
local heartbeat: RBXScriptConnection? = nil

-- What a bot sees of another combatant (positions Reaction seconds old):
-- { Model, Position, Velocity, Health, Distance, Lane, Melee }

-- ------------------------------------------------------------------ lazy champion modules

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(message)
	end
end

local serviceCache: { [string]: any } = {}
-- Services/Champions/<name>Service, or nil while it does not exist (or failed to load).
local function champion(name: string): any?
	local cached = serviceCache[name]
	if cached then
		return cached
	end
	if cached == false then
		return nil
	end
	local folder = script.Parent:FindFirstChild("Champions")
	local module = folder and folder:FindFirstChild(name .. "Service")
	if not module then
		return nil -- not written yet (Rojo may still add it): look again next time
	end
	local ok, result = pcall(require, module)
	if ok and type(result) == "table" then
		serviceCache[name] = result
		return result
	end
	serviceCache[name] = false
	warnOnce("load" .. name, `BotService: {name}Service failed to load: {result}`)
	return nil
end

local logicCache: { [string]: any } = {}
-- Shared/Champions/<name>Logic, or nil.
local function logic(name: string): any?
	local cached = logicCache[name]
	if cached then
		return cached
	end
	if cached == false then
		return nil
	end
	local folder = ReplicatedStorage.Shared:FindFirstChild("Champions")
	local module = folder and folder:FindFirstChild(name .. "Logic")
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok and type(result) == "table" then
		logicCache[name] = result
		return result
	end
	logicCache[name] = false
	warnOnce("logic" .. name, `BotService: {name}Logic failed to load: {result}`)
	return nil
end

-- Calls `module[method](...)` guarded: `fallback` when the module or method is missing or the call errors.
local function guarded(module: any?, label: string, method: string, fallback: any, ...): any
	local fn = module and module[method]
	if type(fn) ~= "function" then
		return fallback
	end
	local ok, result = pcall(fn, ...)
	if not ok then
		warnOnce(label .. "." .. method, `BotService: {label}.{method} errored: {result}`)
		return fallback
	end
	if result == nil then
		return fallback
	end
	return result
end

local function call(name: string, method: string, fallback: any, ...): any
	return guarded(champion(name), name .. "Service", method, fallback, ...)
end

local function logicCall(name: string, method: string, fallback: any, ...): any
	return guarded(logic(name), name .. "Logic", method, fallback, ...)
end

-- The ArenaEventService (written separately), or nil.
local arenaEventsCache: any = nil
local function arenaEvents(): any?
	if arenaEventsCache then
		return arenaEventsCache
	end
	if arenaEventsCache == false then
		return nil
	end
	local module = script.Parent:FindFirstChild("ArenaEventService")
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	arenaEventsCache = if ok and type(result) == "table" then result else false
	return if arenaEventsCache then arenaEventsCache else nil
end

-- ------------------------------------------------------------------ helpers

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function unit(v: Vector3, fallback: Vector3?): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude > 1e-3 then
		return f.Unit
	end
	return fallback or FORWARD
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function randf(): number
	return rng:NextNumber()
end

local function gaussian(): number
	local u1 = math.max(randf(), 1e-6)
	return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * randf())
end

-- `v` turned `degrees` about the vertical axis (as Godot's v.rotated(UP, rad)).
local function rotateY(v: Vector3, degrees: number): Vector3
	local a = math.rad(degrees)
	local c, s = math.cos(a), math.sin(a)
	return Vector3.new(v.X * c + v.Z * s, v.Y, -v.X * s + v.Z * c)
end

-- The bot's ability in `slot` through Shared/Loadout (bots never carry Ability_<slot> attributes, so this is
-- their champion kit).
local function definitionOf(bot, slot: string): any
	return Loadout.Definition(bot.Model, slot, (bot.Champion and bot.Champion.Id) or bot.ChampionId) or EMPTY
end

local function healthOf(model: Model): number
	local health = model:GetAttribute("Health")
	local maxHealth = model:GetAttribute("MaxHealth")
	return (if typeof(health) == "number" then health else 0) / math.max(if typeof(maxHealth) == "number" then maxHealth else 1, 1)
end

local function hitPoints(model: Model): number
	local health = model:GetAttribute("Health")
	return if typeof(health) == "number" then health else 0
end

local function has(model: Model, status: string): boolean
	return CharacterStateService.Has(model, status)
end

local function isObjective(model: Model): boolean
	return model:GetAttribute("Objective") == true
end

local function isSummon(model: Model): boolean
	return model:GetAttribute("Summon") == true
end

local function valid(model: Model?): boolean
	return model ~= nil and model.Parent ~= nil
end

local function alive(model: Model?): boolean
	return model ~= nil and model.Parent ~= nil and CombatService.IsAlive(model)
end

local function teamOf(model: Model): string
	local record = CombatService.Get(model)
	if record then
		return record.TeamId
	end
	local team = model:GetAttribute("TeamId")
	return if typeof(team) == "string" then team else ""
end

local function positionOf(model: Model): Vector3
	local record = CombatService.Get(model)
	if record then
		return record.Root.Position
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else Vector3.zero
end

local function facingOf(model: Model): Vector3
	local record = CombatService.Get(model)
	local root = if record then record.Root else model:FindFirstChild("HumanoidRootPart") :: BasePart?
	return if root then unit(root.CFrame.LookVector) else FORWARD
end

local function hitbox(): number
	return Config.Combat.HitboxRadius
end

local function botPosition(bot): Vector3
	return positionOf(bot.Model)
end

-- Where `model` was `ago` seconds ago (LagCompensation), else where it is.
local function pastPosition(model: Model, ago: number): Vector3
	return LagCompensation.PositionAt(model, ago) or positionOf(model)
end

-- Whether a shot of `radius` from `from` gets to `to` (or `reach` studs along the way, if nearer) without
-- geometry stopping it: a sphere sweep at projectile height, as ProjectileService steps it (walls, pillars,
-- cover, raised ability walls), a little wider so a shot grazing a corner counts as blocked.
local function lineClear(from: Vector3, to: Vector3, radius: number, reach: number?): boolean
	local offset = flat(to - from)
	local distance = math.min(offset.Magnitude - hitbox() * 0.5, reach or INF)
	if distance < 0.5 then
		return true
	end
	local height = Config.Arena.FloorY + Config.Combat.ProjectileHeight
	local origin = Vector3.new(from.X, height, from.Z)
	return workspace:Spherecast(origin, radius + 0.15, offset.Unit * distance, ArenaQuery.GetCollisionParams()) == nil
end

-- Whether the bot's projectile ability would reach `point` (true for anything that is not a projectile).
local function shotClear(bot, definition, point: Vector3): boolean
	local projectile = definition.Projectile
	if type(projectile) ~= "table" then
		return true
	end
	return lineClear(botPosition(bot), point, projectile.Radius or 0.5, projectile.Range or INF)
end

-- Bots whose damage comes from projectiles (their basic attack is one): they pick and position for sight.
local function shooter(bot): boolean
	return type(definitionOf(bot, "Primary").Projectile) == "table"
end

-- Test instrumentation: a projectile shot leaving now toward `point`, and whether a wall was in the way.
local function countShot(bot, definition, point: Vector3)
	if type(definition.Projectile) == "table" then
		bot.Shots += 1
		if not shotClear(bot, definition, point) then
			bot.BlindShots += 1
		end
	end
end

local function selfSeen(bot, melee: boolean?)
	return {
		Model = bot.Model,
		Position = botPosition(bot),
		Velocity = Vector3.zero,
		Health = healthOf(bot.Model),
		Distance = 0,
		Lane = bot.Lane,
		Melee = melee == true,
	}
end

-- The playable footprint the bot fights in (port addition: only combatants inside it are seen, so practice
-- dummies and lobby players far off never count as enemies or allies).
local REGIONS = { Config.Arena, Config.Practice, Config.Lobby }
-- Regions that come and go at runtime (Trials rooms: TrialService adds each room's region while it stands). Spawn
-- checks them after REGIONS; a bot moved to another room gets its new one through SetRegion.
BotService.ExtraRegions = {} :: { any }
local function insideRegion(position: Vector3, region, pad: number): boolean
	local center = region.Center or Vector3.zero
	local ax, az = math.abs(position.X - center.X), math.abs(position.Z - center.Z)
	return ax <= region.HalfSizeX + pad
		and az <= region.HalfSizeZ + pad
		and ax + az <= region.HalfSizeX + region.HalfSizeZ - region.CornerCut + pad * 2
end

-- Lazily rolls whether the bot takes Tamamo's Mirror Fox `clone` for the real thing: never its own team's;
-- an enemy clone is rolled once (Difficulty.Fooled) and remembered.
local function fooledBy(bot, clone: Model): boolean
	if teamOf(clone) == bot.Team then
		return false
	end
	local known = bot.Fooled[clone]
	if known ~= nil then
		return known
	end
	if bot.FooledCount > 32 then
		table.clear(bot.Fooled)
		bot.FooledCount = 0
	end
	local fooled = randf() < (bot.Difficulty.Fooled or 0.45)
	bot.Fooled[clone] = fooled
	bot.FooledCount += 1
	local tamamo = champion("Tamamo")
	local tally = tamamo and tamamo.Tally
	if type(tally) == "table" and not table.isfrozen(tally) then
		tally.FoolRolls = (tally.FoolRolls or 0) + 1
		if fooled then
			tally.Fooled = (tally.Fooled or 0) + 1
		end
	end
	return fooled
end

-- The world as the bot sees it: positions `Reaction` seconds old, the enemies it can see (not invisible,
-- not underground, nearest first), its living allies, and the centre orb if it is up (not an enemy):
-- returns enemies, allies, orb (or nil).
local function perceive(bot)
	local reaction = bot.Difficulty.Reaction
	local me = botPosition(bot)
	local enemies, allies = {}, {}
	local orb = nil
	for other, record in CombatService.GetCombatants() do
		if other == bot.Model or not record.Alive or not other.Parent then
			continue
		end
		if bot.Region and not insideRegion(record.Root.Position, bot.Region, 6) then
			continue
		end
		local objective = isObjective(other)
		if isSummon(other) and record.TeamId == bot.Team then
			continue -- an ally's summon (Skadi's owl) is no one to heal, guard or regroup on
		end
		if other:GetAttribute("Decoy") ~= nil and not fooledBy(bot, other) then
			continue -- a Mirror Fox: allies ignore it, enemies only see it when fooled (Difficulty.Fooled)
		end
		local enemy = (record.TeamId ~= bot.Team or (bot.Objective ~= nil and CombatService.IsHostileOverride(bot.Model, other))) and not objective
		if enemy and bot.Objective ~= nil and flat(record.Root.Position - me).Magnitude > (bot.Objective.Sight or INF) then
			continue -- a world soldier (BotService.SetObjective) only fights what is near it
		end
		if enemy and bot.Objective ~= nil and type(bot.Objective.Ignore) == "function" and bot.Objective.Ignore(other) then
			continue -- and leaves alone what its objective says to (an enemy in its own camp)
		end
		if enemy and (has(other, "Invisible") or has(other, "Burrowed") or has(other, "Phased")) then
			continue
		end
		local now = pastPosition(other, reaction)
		local before = pastPosition(other, reaction + 0.15)
		local definition = ChampionDefinitions[record.ChampionId]
		local lane = if definition and definition.Lane then definition.Lane else ""
		local seen = {
			Model = other,
			Position = now,
			Velocity = flat(now - before) / 0.15,
			Health = healthOf(other),
			-- to the body's edge for a big Trials mob or boss (CombatService.HitboxBonus; 0 for every champion), so melee
			-- bots swing from its edge instead of walking into its centre
			Distance = math.max(flat(now - me).Magnitude - CombatService.HitboxBonus(other), 0),
			Lane = lane,
			Melee = lane == "Melee",
		}
		if objective then
			orb = seen
		elseif enemy then
			table.insert(enemies, seen)
		else
			table.insert(allies, seen)
		end
	end
	table.sort(enemies, function(a, b)
		return a.Distance < b.Distance
	end)
	return enemies, allies, orb
end

-- Where `target` will be when something reaching it after `delay` seconds arrives (led by the bot's Lead
-- skill), with one refinement of the intercept for a shot of `speed` studs/s (0: instant).
local function predict(bot, target, delay: number, speed: number): Vector3
	local lead = bot.Difficulty.Lead
	local position = target.Position + target.Velocity * delay * lead
	if speed > 0 then
		local travel = flat(position - botPosition(bot)).Magnitude / speed
		position = target.Position + target.Velocity * (delay + travel) * lead
	end
	return position
end

-- Aims from the bot at `point` with its aim wobble applied.
local function wobble(bot, point: Vector3): Vector3
	local from = botPosition(bot)
	local offset = flat(point - from)
	if offset.Magnitude < 0.5 then
		return point
	end
	local turned = rotateY(offset, gaussian() * bot.Difficulty.AimError)
	return Vector3.new(from.X + turned.X, point.Y, from.Z + turned.Z)
end

-- The point to aim an ability at `target` (an enemy or an ally), from its definition.
local function aimAt(bot, definition, target): Vector3
	local delay = definition.CastTime or 0
	local projectile = definition.Projectile
	local speed = if type(projectile) == "table" then projectile.Speed or 0 else 0
	if type(definition.Splash) == "table" then
		delay += definition.Splash.FlightTime or 0
	elseif type(definition.Gamble) == "table" then
		delay += definition.Gamble.FlightTime or 0
	elseif type(definition.OilPool) == "table" then
		delay += definition.OilPool.FlightTime or 0
	elseif type(definition.Bloom) == "table" then
		delay += definition.Bloom.FlightTime or 0
	elseif type(definition.Whirlpool) == "table" then
		delay += definition.Whirlpool.Gather or 0
	elseif type(definition.Area) == "table" and definition.Area.Warning ~= nil then
		delay += definition.Area.Warning
	elseif type(definition.Dash) == "table" and definition.Dash.Leap ~= nil then
		-- a leap lands after its air time (Bront's 0.9s arc): lead the target to where they will be
		delay += (definition.Dash.Startup or 0) + (definition.Dash.Duration or 0)
	end
	return wobble(bot, predict(bot, target, delay, speed))
end

-- A point `distance` studs from the bot, away from the enemies' centre.
local function awayPoint(bot, enemies, distance: number): Vector3
	local me = botPosition(bot)
	local push = Vector3.zero
	for _, enemy in enemies do
		if enemy.Distance < 25 then
			push += unit(me - enemy.Position) / math.max(enemy.Distance, 2)
		end
	end
	local centre = if bot.Region then bot.Region.Center or Vector3.zero else Config.Arena.Center
	local direction = unit(push, unit(me - centre))
	return me + direction * distance
end

local function countNear(list, point: Vector3, radius: number): number
	local count = 0
	for _, seen in list do
		if flat(seen.Position - point).Magnitude <= radius + hitbox() * 0.5 then
			count += 1
		end
	end
	return count
end

-- The enemy projectile that will reach the bot soonest, if one is on course for it: (projectile, seconds) or
-- (nil, -1). A bot only notices a shot once it has been in the air for its Reaction time.
local function incoming(bot, horizon: number): (any?, number)
	local me = botPosition(bot)
	local best, bestTime = nil, -1
	for _, p in ProjectileService.GetActive() do
		local owner = p.Owner
		if not valid(owner) or teamOf(owner) == bot.Team or p.Age < bot.Difficulty.Reaction then
			continue
		end
		local direction = flat(p.Direction)
		local offset = flat(me - p.Position)
		local along = offset:Dot(direction)
		if along > 0 and along <= p.Remaining then
			local miss = (offset - direction * along).Magnitude
			local time = along / math.max(p.Speed, 1)
			if miss < hitbox() + p.Radius + 0.6 and time <= horizon and (bestTime < 0 or time < bestTime) then
				best, bestTime = p, time
			end
		end
	end
	return best, bestTime
end

-- Whether an ally (or the bot) is being dived: an enemy melee within `range` of a non-melee one. The diver.
local function divedAlly(bot, enemies, allies, range: number)
	local protect = table.clone(allies)
	table.insert(protect, selfSeen(bot, bot.Lane == "Melee"))
	for _, enemy in enemies do
		if enemy.Melee then
			for _, ally in protect do
				if not ally.Melee and flat(enemy.Position - ally.Position).Magnitude <= range then
					return enemy
				end
			end
		end
	end
	return nil
end

local function nearestOf(ctx)
	return ctx.Enemies[1]
end

-- ------------------------------------------------------------------ acting

-- Turns the body (its AimAlign, like a player's) to face planar `direction`.
local function setFacing(bot, direction: Vector3)
	local align = bot.Align
	if align and align.Parent then
		align.CFrame = CFrame.lookAt(Vector3.zero, direction)
	end
end

local function face(bot, point: Vector3)
	local direction = unit(point - botPosition(bot), bot.Facing)
	bot.Facing = direction
	local model = bot.Model
	if not (has(model, "Stunned") or has(model, "Petrified") or has(model, "Gilded")) then
		setFacing(bot, direction)
	end
end

local function readySlot(bot, slot: string): boolean
	return AbilityService.BotReady(bot.Model, slot)
end

local function holding(bot, slot: string): boolean
	return AbilityService.BotHolding(bot.Model, slot)
end

-- A bot's skill roll for using an ability now (its basic attack always goes).
local function willing(bot): boolean
	return randf() < bot.Difficulty.Skill
end

-- Remembers a Recast window this bot opened (Oren's Ink Lunge), for orenRecast: the AbilityService keeps the
-- real one privately, opened at the dash's start (where the body stands as the ability fires).
local function noteRecast(bot, slot: string, definition)
	local recast = definition and definition.Recast
	if type(recast) == "table" and recast.Window then
		bot.Recasts[slot] = { Origin = botPosition(bot), Until = os.clock() + recast.Window }
	end
end

-- The open Recast window of `slot` ({Origin, Until}) or nil: AbilityService.BotRecast if the engine exposes
-- it, else the one this bot noted.
local function recastOf(bot, slot: string)
	local engine = (AbilityService :: any).BotRecast
	if type(engine) == "function" then
		local ok, recast = pcall(engine, bot.Model, slot)
		if ok then
			return recast
		end
	end
	return bot.Recasts[slot]
end

local pressNow -- forward

-- Presses `slot` aiming at `aimPoint`. For a cast with a CastTime the release is sent when it ends, re-aimed
-- by `reaim` then (late aim). A dash runs from the server's handler. Returns whether the server took it.
local holdForBeat -- forward
local function press(bot, slot: string, aimPoint: Vector3, reaim: (() -> Vector3)?, pick: any?): boolean
	local definition = definitionOf(bot, slot)
	if BotService.LosChecksEnabled and not shotClear(bot, definition, aimPoint) then
		return false -- a wall would take it: hold the shot (the bot retargets or strafes for sight)
	end
	if bot.ChampionId == "Lyra" and holdForBeat(bot, slot, aimPoint, reaim, pick) then
		return true
	end
	return pressNow(bot, slot, aimPoint, reaim, pick)
end

-- Lyra's Tempo: with chance Difficulty.Beat she times the press onto her next beat (at most one beat away),
-- pressing in step when it comes (re-checked then); otherwise, or already on the beat, she presses now.
holdForBeat = function(bot, slot: string, aimPoint: Vector3, reaim: (() -> Vector3)?, pick: any?): boolean
	if randf() >= (bot.Difficulty.Beat or 0) then
		return false
	end
	local now = serverNow()
	local offset = logicCall("Lyra", "BeatOffset", nil, bot.Model, now)
	local window = logicCall("Lyra", "Window", nil)
	local nextIn = logicCall("Lyra", "NextBeatIn", nil, bot.Model, now)
	if type(offset) ~= "number" or type(window) ~= "number" or type(nextIn) ~= "number" then
		return false -- LyraLogic not there: press now
	end
	if math.abs(offset) <= window * 0.6 then
		return false
	end
	bot.BeatPress = { Slot = slot, Aim = aimPoint, Reaim = reaim, Pick = pick, At = now + nextIn }
	bot.BeatWaits += 1
	return true
end

-- The held press, on the beat (in step): dropped if the bot can no longer act or the slot is not ready.
local function beatRelease(bot)
	local held = bot.BeatPress
	bot.BeatPress = nil
	local model = bot.Model
	if not alive(model) or bot.Casting ~= nil or has(model, "Casting") or has(model, "Dashing") or not readySlot(bot, held.Slot) then
		return
	end
	for _, status in LOCKED do
		if has(model, status) then
			return
		end
	end
	if held.Slot ~= "Primary" and has(model, "Silenced") then
		return
	end
	local aim = if held.Reaim then held.Reaim() else held.Aim
	pressNow(bot, held.Slot, aim, held.Reaim, held.Pick)
end

pressNow = function(bot, slot: string, aimPoint: Vector3, reaim: (() -> Vector3)?, pick: any?): boolean
	face(bot, aimPoint)
	local ok, outcome = pcall(AbilityService.BotRequest, bot.Model, slot, aimPoint, pick)
	if not ok then
		warnOnce("request" .. bot.ChampionId .. slot, `BotService: {bot.ChampionId} {slot} request errored: {outcome}`)
		outcome = { Ok = false, Reason = "Error" }
	end
	if not outcome.Ok then
		local key = `{slot}:{outcome.Reason}`
		bot.Rejects[key] = (bot.Rejects[key] or 0) + 1
		return false
	end
	bot.Uses[slot] = (bot.Uses[slot] or 0) + 1
	if valid(bot.Target) and isObjective(bot.Target) then
		bot.OrbPresses += 1
	end
	if outcome.Reason == "Recast" then
		bot.Recasts[slot] = nil
	end
	local fired = outcome.Fired
	if fired == nil then
		return true
	end
	if (fired.CastTime or 0) <= 0 then
		countShot(bot, fired.Definition, aimPoint)
		noteRecast(bot, slot, fired.Definition)
	else
		bot.Casting = {
			Slot = slot,
			ReleaseAt = os.clock() + fired.CastTime - 0.02,
			Definition = fired.Definition,
			Reaim = reaim or function()
				return aimPoint
			end,
		}
	end
	return true
end

local function aimCallable(bot, definition, target): () -> Vector3
	return function()
		return aimAt(bot, definition, target)
	end
end

-- Cancels the bot's wind-up (its aim walled off by the release), as a player's Cancel Cast key would:
-- AbilityService.BotCancel if the engine exposes it, else the same steps as AbilityService's onCancel.
local function cancelCast(bot, slot: string, definition)
	local model = bot.Model
	local engine = (AbilityService :: any).BotCancel
	if type(engine) == "function" then
		pcall(engine, model)
		return
	end
	if definition.Cancellable == false or not CharacterStateService.CancelCast(model) then
		return
	end
	CooldownService.Reset(model, slot, nil)
	if definition.Tails then
		call("Tamamo", "Refund", nil, model, definition) -- Nine Tails: a cancelled wind-up gives its tails back
	end
	CombatEvent:FireAllClients("CastCancelled", { Target = model, Slot = slot })
end

-- ------------------------------------------------------------------ intents (each returns true if it pressed)

local Intents = {}
local Plans = {}

function Intents.Attack(bot, slot, plan, definition, ctx): boolean
	local target = ctx.Target
	if target == nil or target.Distance > plan.Range then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, target), aimCallable(bot, definition, target))
end

function Intents.Poke(bot, slot, plan, definition, ctx): boolean
	local target = ctx.Target
	if target == nil or target.Distance > plan.Range or target.Distance < (plan.MinRange or 0) or not willing(bot) then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, target), aimCallable(bot, definition, target))
end

function Intents.Engage(bot, slot, plan, definition, ctx): boolean
	local target = ctx.Target
	if target == nil or target.Distance > plan.Range or target.Distance < (plan.MinRange or 0) then
		return false
	end
	-- dive when healthy, or onto a weak target
	if (ctx.Health < 0.35 and target.Health > 0.3) or not willing(bot) then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, target), aimCallable(bot, definition, target))
end

function Intents.Escape(bot, slot, plan, definition, ctx): boolean
	local nearest = nearestOf(ctx)
	if nearest == nil or ctx.Health > (plan.Below or 0.4) or nearest.Distance > 10 or not willing(bot) then
		return false
	end
	local reach = if type(definition.Dash) == "table" then definition.Dash.Distance else 12
	return press(bot, slot, awayPoint(bot, ctx.Enemies, reach))
end

function Intents.Counter(bot, slot, plan, _definition, ctx): boolean
	local shot, shotTime = incoming(bot, 0.35)
	local nearest = nearestOf(ctx)
	local melee = nearest ~= nil and nearest.Melee and nearest.Distance < 4.5 and has(nearest.Model, "Casting")
	local projectileComing = shot ~= nil and shotTime > 0.05
	if not projectileComing and not (melee and not plan.Projectiles) then
		return false
	end
	if randf() > bot.Difficulty.Dodge then
		return false
	end
	local toward = if projectileComing then shot.Position else nearest.Position
	return press(bot, slot, toward)
end

function Intents.SelfShield(bot, slot, plan, _definition, ctx): boolean
	local nearest = nearestOf(ctx)
	if ctx.Health > (plan.Below or 0.5) or nearest == nil or nearest.Distance > (plan.Near or 14) or not willing(bot) then
		return false
	end
	return press(bot, slot, nearest.Position)
end

-- A shield cast at whoever is nearest the aim point: the most hurt of the bot and its allies in Range with an
-- enemy close to them. The aim point is that ally's position, so the server's nearest-to-the-aim pick lands on
-- them (only the bot itself counts unless the definition carries AllyShield).
function Intents.AllyShield(bot, slot, plan, definition, ctx): boolean
	local function threatened(position: Vector3): boolean
		for _, enemy in ctx.Enemies do
			if flat(enemy.Position - position).Magnitude <= 14 then
				return true
			end
		end
		return false
	end
	local me = botPosition(bot)
	local best = nil
	local lowest = plan.Below or 0.6
	if ctx.Health < lowest and threatened(me) then
		best = me
		lowest = ctx.Health
	end
	if definition.AllyShield ~= nil then
		for _, ally in ctx.Allies do
			if ally.Distance <= (plan.Range or 28) and ally.Health < lowest and threatened(ally.Position) then
				best = ally.Position
				lowest = ally.Health
			end
		end
	end
	if best == nil or not willing(bot) then
		return false
	end
	return press(bot, slot, best)
end

function Intents.TeamShield(bot, slot, plan, _definition, ctx): boolean
	local hurt = 0
	for _, ally in ctx.Allies do
		if ally.Distance <= plan.Radius and ally.Health < 0.65 then
			hurt += 1
		end
	end
	local nearest = nearestOf(ctx)
	if (hurt == 0 and ctx.Health > 0.5) or nearest == nil or nearest.Distance > 15 or not willing(bot) then
		return false
	end
	return press(bot, slot, nearest.Position)
end

-- The most hurt ally within `range` below `below` health (the bot itself counts).
local function neediest(bot, ctx, range: number, below: number)
	local best = nil
	for _, ally in ctx.Allies do
		if ally.Distance <= range and ally.Health < below and (best == nil or ally.Health < best.Health) then
			best = ally
		end
	end
	if ctx.Health < below and (best == nil or ctx.Health < best.Health) then
		best = selfSeen(bot)
	end
	return best
end

-- Where an ally (or the bot) is seen now (Reaction seconds late), with the velocity it is seen moving at.
local function seenNow(bot, model: Model)
	if model == bot.Model then
		return selfSeen(bot)
	end
	local reaction = bot.Difficulty.Reaction
	local position = pastPosition(model, reaction)
	return {
		Model = model,
		Position = position,
		Velocity = flat(position - pastPosition(model, reaction + 0.15)) / 0.15,
		Health = healthOf(model),
		Distance = flat(position - botPosition(bot)).Magnitude,
		Lane = "",
		Melee = false,
	}
end

-- Where to aim a heal so it meets `ally`: their seen position led by their velocity over the Reaction lag plus
-- the time the heal still takes to reach them (`whole`: the wind-up too, else only the flight), as far as the
-- bot's Lead allows. The lead is capped (HEAL_LEAD_CAP studs): strafing allies turn, and the heals catch a
-- little wide. Ostra's bud waits Bloom.Delay, which is led only by half (allies drift, not dash, in a fight).
local function healAim(bot, definition, ally: Model, whole: boolean): Vector3
	local seen = seenNow(bot, ally)
	if ally == bot.Model then
		return seen.Position
	end
	local delay = if whole then definition.CastTime or 0 else 0
	for _, key in { "Splash", "Bloom" } do
		local entry = definition[key]
		if type(entry) == "table" then
			delay += (entry.FlightTime or 0) + (entry.Delay or 0) * 0.5
		end
	end
	local projectile = definition.Projectile
	if type(projectile) == "table" then
		delay += seen.Distance / math.max(projectile.Speed or 1, 1)
	end
	local horizon = (bot.Difficulty.Reaction + delay) * bot.Difficulty.Lead
	local lead = seen.Velocity * horizon
	if lead.Magnitude > HEAL_LEAD_CAP then
		lead = lead.Unit * HEAL_LEAD_CAP
	end
	return wobble(bot, seen.Position + lead)
end

-- The late aim of a heal with a wind-up: re-read the ally at release and lead only what is left.
local function healReaim(bot, definition, ally: Model): () -> Vector3
	return function()
		if not alive(ally) then
			return botPosition(bot) + bot.Facing * 5
		end
		return healAim(bot, definition, ally, false)
	end
end

-- Whether a shot of `definition` from the bot at `ally` would reach them before any enemy (Tide Orb heals the
-- first ally it reaches, or hits the first enemy in the way).
local function laneToAlly(bot, definition, ally, enemies): boolean
	local from = flat(botPosition(bot))
	local to = flat(ally.Position)
	local offset = to - from
	local length = offset.Magnitude
	if length < 0.5 then
		return true
	end
	local direction = offset / length
	local radius = definition.Projectile.Radius or 0.5
	local contact = hitbox() + radius + 0.4
	local allyReach = length - (hitbox() + radius) * Config.Combat.AllyHitScale
	for _, enemy in enemies do
		local e = flat(enemy.Position) - from
		local along = e:Dot(direction)
		if along > 0 and along < math.max(allyReach, 0.5) and (e - direction * along).Magnitude < contact then
			return false
		end
	end
	return true
end

-- Test instrumentation: tells HealListeners a heal went out (when `pressed`) at `ally` (nil: an enemy).
local function noteHeal(bot, definition, ally, pressed: boolean): boolean
	if pressed then
		for _, fn in BotService.HealListeners do
			pcall(fn, bot.Model, definition.Id or "", ally and ally.Model, if ally then ally.Health else 0)
		end
	end
	return pressed
end

function Intents.Heal(bot, slot, plan, definition, ctx): boolean
	local ally = neediest(bot, ctx, plan.Range, plan.Below or 0.8)
	if ally == nil then
		return false
	end
	return noteHeal(bot, definition, ally, press(bot, slot, healAim(bot, definition, ally.Model, true), healReaim(bot, definition, ally.Model)))
end

function Intents.Cleanse(bot, slot, plan, _definition, ctx): boolean
	local candidates = table.clone(ctx.Allies)
	table.insert(candidates, selfSeen(bot))
	for _, ally in candidates do
		if ally.Distance <= plan.Range then
			for _, status in CLEANSE_WORTHY do
				if has(ally.Model, status) then
					return willing(bot) and press(bot, slot, ally.Position)
				end
			end
		end
	end
	return false
end

-- Crowd control on an enemy melee diving the bot or a squishy ally; otherwise on the target in range.
function Intents.Peel(bot, slot, plan, definition, ctx): boolean
	local diver = divedAlly(bot, ctx.Enemies, ctx.Allies, 9)
	local target = diver or ctx.Target
	if target == nil or target.Distance > plan.Range or not willing(bot) then
		return false
	end
	if diver == nil and isObjective(target.Model) then
		return false -- no crowd control wasted on the orb
	end
	if diver == nil and target.Health > 0.5 and randf() < 0.5 then
		return false -- hold it for a dive more often than not
	end
	return press(bot, slot, aimAt(bot, definition, target), aimCallable(bot, definition, target))
end

-- A ground area at the best enemy cluster in range (the target if nothing better).
function Intents.Area(bot, slot, plan, definition, ctx): boolean
	local best, bestCount = nil, 0
	for _, enemy in ctx.Enemies do
		if enemy.Distance <= plan.Range then
			local count = countNear(ctx.Enemies, enemy.Position, plan.Radius)
			if has(enemy.Model, "Rooted") or has(enemy.Model, "Stunned") then
				count += 1
			end
			if count > bestCount then
				best, bestCount = enemy, count
			end
		end
	end
	if best == nil or (bestCount < 2 and randf() < 0.4) or not willing(bot) then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, best), aimCallable(bot, definition, best))
end

function Intents.SelfArea(bot, slot, plan, _definition, ctx): boolean
	local count = countNear(ctx.Enemies, botPosition(bot), plan.Radius)
	local needed = plan.Targets or 1
	if plan.Cleanses then
		for _, ally in ctx.Allies do
			if ally.Distance <= plan.Radius and (has(ally.Model, "Stunned") or has(ally.Model, "Rooted")) then
				count = math.max(count, needed)
			end
		end
	end
	local target = ctx.Target
	local weak = target ~= nil and target.Distance <= plan.Radius and target.Health < 0.35
	if (count < needed and not (weak and count >= 1)) or not willing(bot) then
		return false
	end
	return press(bot, slot, if target then target.Position else botPosition(bot) + bot.Facing)
end

-- A projectile wall or bubble: in the path of a shot about to hit the bot, or over a hurt ally in range.
function Intents.Barrier(bot, slot, plan, definition, ctx): boolean
	local shot, shotTime = incoming(bot, 0.8)
	if shot ~= nil and shotTime > 0.15 and randf() < bot.Difficulty.Dodge then
		local barrier = definition.Barrier
		local dome = type(barrier) == "table" and barrier.Radius ~= nil
		return press(bot, slot, if dome then botPosition(bot) else shot.Position)
	end
	if plan.Range ~= nil then
		local ally = neediest(bot, ctx, plan.Range, 0.45)
		local nearest = nearestOf(ctx)
		if ally ~= nil and nearest ~= nil and nearest.Distance < 30 and willing(bot) then
			return press(bot, slot, ally.Position)
		end
	end
	return false
end

function Intents.Custom(bot, slot, plan, definition, ctx): boolean
	local fn = Plans[plan.Plan or ""]
	if fn == nil then
		return false
	end
	return fn(bot, slot, plan, definition, ctx)
end

-- ------------------------------------------------------------------ custom plans

-- Thessa: a rod at the target's feet, for Forked Lightning and Thunderhead to detonate.
function Plans.Rod(bot, slot, _plan, definition, ctx): boolean
	local target = ctx.Target
	if target == nil or target.Distance > (definition.Range or 20) or not willing(bot) then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, target))
end

-- Thessa: call the storm while an enemy stands near one of her rods.
function Plans.Storm(bot, slot, _plan, definition, ctx): boolean
	local radius = definition.Storm.Radius
	for _, rod in RodService.OwnedBy(bot.Model) do
		if countNear(ctx.Enemies, rod.Position, radius - 1) > 0 then
			return willing(bot) and press(bot, slot, rod.Position)
		end
	end
	return false
end

-- Maren: Tide Orb heals the first ally it reaches, so it goes to the most hurt ally it has a clear lane to (no
-- enemy in front of them), led like her other heals; else at her target.
function Plans.TideOrb(bot, slot, _plan, definition, ctx): boolean
	local range = definition.Projectile.Range - 2
	local ally = nil
	for _, seen in ctx.Allies do
		if isObjective(seen.Model) or seen.Distance > range or seen.Health >= 0.8 then
			continue
		end
		if (ally == nil or seen.Health < ally.Health) and laneToAlly(bot, definition, seen, ctx.Enemies) then
			ally = seen
		end
	end
	if ally ~= nil then
		return noteHeal(bot, definition, ally, press(bot, slot, healAim(bot, definition, ally.Model, true), healReaim(bot, definition, ally.Model)))
	end
	local target = ctx.Target
	if target == nil or target.Distance > range then
		return false
	end
	return noteHeal(bot, definition, nil, press(bot, slot, aimAt(bot, definition, target), aimCallable(bot, definition, target)))
end

-- Mammon: start the potion shuffle, then throw a moment later (whatever is lit).
function Plans.Gamble(bot, slot, plan, definition, ctx): boolean
	local target = ctx.Target
	if holding(bot, slot) then
		if os.clock() < bot.GambleAt or target == nil or target.Distance > plan.Range then
			return false
		end
		return press(bot, slot, aimAt(bot, definition, target))
	end
	if target == nil or target.Distance > plan.Range + 4 or not willing(bot) then
		return false
	end
	bot.GambleAt = os.clock() + 0.5 + randf() * 1.5
	return press(bot, slot, target.Position)
end

-- Plutus: raise the ring when an enemy melee is on him (trap them in, or wall them off).
function Plans.Ring(bot, slot, _plan, _definition, ctx): boolean
	if holding(bot, slot) then
		return false -- let it stand until it falls
	end
	local nearest = nearestOf(ctx)
	if nearest == nil or nearest.Distance > 6.5 or not willing(bot) then
		return false
	end
	return press(bot, slot, nearest.Position)
end

-- Plutus: burrow toward a target out of reach, surface on top of them.
function Plans.Burrow(bot, slot, _plan, _definition, ctx): boolean
	local target = ctx.Target
	if holding(bot, slot) then
		local long = os.clock() - bot.BurrowedAt > 2.1
		if (target ~= nil and target.Distance < 2.5) or long then
			return press(bot, slot, botPosition(bot) + bot.Facing)
		end
		return false
	end
	if target == nil or target.Distance < 8 or target.Distance > 22 or ctx.Health < 0.4 or not willing(bot) then
		return false
	end
	if press(bot, slot, target.Position) then
		bot.BurrowedAt = os.clock()
		return true
	end
	return false
end

-- ------------------------------------------------------------------ Ostra

-- Whether Ostra's beam could reach `target` now (range and line of sight, as the server checks it).
local function rayReaches(bot, target: Model?, range: number): boolean
	if not alive(target) then
		return false
	end
	local model = target :: Model
	if flat(positionOf(model) - botPosition(bot)).Magnitude > range then
		return false
	end
	local sight = call("Ostra", "HasSight", nil, bot.Model, model)
	if sight == nil then
		-- OstraService not there yet: a thin sight line at projectile height
		return lineClear(botPosition(bot), positionOf(model), 0.1)
	end
	return sight == true
end

-- Ray of Dawn: on the most hurt ally in range (the one it pours into now unless another is clearly worse off);
-- an enemy is only burnt while every ally in reach is healthy.
function Plans.Ray(bot, slot, _plan, definition, ctx): boolean
	local range = (definition.Range or 22) - 1
	local best, bestScore = nil, 0.95
	for _, ally in ctx.Allies do
		if isObjective(ally.Model) or not rayReaches(bot, ally.Model, range) then
			continue
		end
		local score = ally.Health - (if ally.Model == bot.RayTarget then 0.12 else 0)
		if score < bestScore then
			best, bestScore = ally, score
		end
	end
	if best == nil and ctx.Target ~= nil and not isObjective(ctx.Target.Model) and rayReaches(bot, ctx.Target.Model, range) then
		best = ctx.Target
	end
	if best == nil then
		bot.RayTarget = nil
		return false
	end
	bot.RayTarget = best.Model
	return press(bot, slot, best.Position)
end

-- Keeps the beam's lease up between thinks: the press again as soon as the 0.25s cooldown allows.
local function keepRay(bot)
	local model = bot.Model
	local target = bot.RayTarget
	local range = definitionOf(bot, "Primary").Range or 22
	if not rayReaches(bot, target, range + 0.5) then
		bot.RayTarget = nil
		return
	end
	if bot.Casting ~= nil or has(model, "Casting") or has(model, "Dashing") or not readySlot(bot, "Primary") then
		return
	end
	for _, status in LOCKED do
		if has(model, status) then
			return
		end
	end
	press(bot, "Primary", pastPosition(target, bot.Difficulty.Reaction))
end

-- Morning Bloom: at a hurt ally's feet in a fight (where most hurt allies stand), else, with both charges, in
-- the path of an enemy closing in (the bloom roots them).
function Plans.Bloom(bot, slot, plan, definition, ctx): boolean
	if not willing(bot) then
		return false
	end
	local radius = definition.Area.Radius
	local candidates = table.clone(ctx.Allies)
	table.insert(candidates, selfSeen(bot))
	local best, bestScore = nil, 0
	for _, ally in candidates do
		if isObjective(ally.Model) or ally.Distance > plan.Range or ally.Health > 0.8 then
			continue
		end
		if countNear(ctx.Enemies, ally.Position, 14) == 0 then
			continue
		end
		local score = 0
		for _, other in candidates do
			if other.Health < 0.9 and flat(other.Position - ally.Position).Magnitude <= radius then
				score += 1 - other.Health
			end
		end
		if score > bestScore then
			best, bestScore = ally, score
		end
	end
	if best ~= nil then
		return noteHeal(bot, definition, best, press(bot, slot, healAim(bot, definition, best.Model, true)))
	end
	local full = CooldownService.GetChargesFullAt(bot.Model, slot) <= serverNow()
	local me = botPosition(bot)
	for _, enemy in ctx.Enemies do
		if full and enemy.Distance <= plan.Range and enemy.Distance >= 6 and enemy.Velocity.Magnitude > 5
			and enemy.Velocity:Dot(me - enemy.Position) > 0
		then
			-- where they will be when the bud blooms
			local at = predict(bot, enemy, (definition.Bloom.FlightTime or 0) + (definition.Bloom.Delay or 0), 0)
			return noteHeal(bot, definition, nil, press(bot, slot, wobble(bot, at)))
		end
	end
	return false
end

-- Dawnlink: onto the melee ally once they are in the thick of it (an enemy on them), or any ally in trouble.
function Plans.Link(bot, slot, plan, _definition, ctx): boolean
	local best = nil
	for _, ally in ctx.Allies do
		if ally.Distance > plan.Range or isObjective(ally.Model) then
			continue
		end
		local engaged = countNear(ctx.Enemies, ally.Position, 7) > 0
		if ally.Melee and engaged and ally.Health < 0.95 then
			best = ally
			break
		end
		if engaged and ally.Health < 0.5 and (best == nil or ally.Health < best.Health) then
			best = ally
		end
	end
	if best == nil or ctx.Health < 0.3 or not willing(bot) then
		return false
	end
	return press(bot, slot, best.Position)
end

-- Daybreak: an enemy within reach of her, or on her backline (a ranged ally) and in her cone's reach.
function Plans.Daybreak(bot, slot, plan, definition, ctx): boolean
	local coneRange = definition.Cone.Range - 1
	local pick = nil
	for _, enemy in ctx.Enemies do
		if enemy.Distance <= plan.Range then
			pick = enemy
			break
		end
	end
	if pick == nil then
		for _, ally in ctx.Allies do
			if ally.Lane ~= "Ranged" then
				continue
			end
			for _, enemy in ctx.Enemies do
				if enemy.Distance <= coneRange and flat(enemy.Position - ally.Position).Magnitude <= plan.Range then
					pick = enemy
					break
				end
			end
			if pick ~= nil then
				break
			end
		end
	end
	if pick == nil or not willing(bot) then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, pick), aimCallable(bot, definition, pick))
end

-- Second Sunrise: on an ally (or herself) under Below health with an enemy on them.
function Plans.Sunrise(bot, slot, plan, _definition, ctx): boolean
	local candidates = table.clone(ctx.Allies)
	table.insert(candidates, selfSeen(bot))
	local best = nil
	for _, ally in candidates do
		if ally.Distance > plan.Range or ally.Health >= plan.Below or isObjective(ally.Model) then
			continue
		end
		if call("Ostra", "SunriseMarked", false, ally.Model) == true or countNear(ctx.Enemies, ally.Position, 14) == 0 then
			continue
		end
		if best == nil or ally.Health < best.Health then
			best = ally
		end
	end
	if best == nil or not willing(bot) then
		return false
	end
	return press(bot, slot, positionOf(best.Model))
end

-- Sunstep: away when hurt with an enemy on her, else through a hurt ally a few studs off (heal and haste).
function Plans.Sunstep(bot, slot, plan, definition, ctx): boolean
	local reach = definition.Dash.Distance
	local nearest = nearestOf(ctx)
	if nearest ~= nil and ctx.Health < plan.Below and nearest.Distance < 9 then
		return willing(bot) and press(bot, slot, awayPoint(bot, ctx.Enemies, reach))
	end
	local me = botPosition(bot)
	for _, ally in ctx.Allies do
		if ally.Health < 0.6 and ally.Distance >= 3 and ally.Distance <= reach - 2 and willing(bot) then
			local beyond = me + unit(ally.Position - me) * reach
			-- not into the enemies: the far side of the ally must not land on the nearest enemy
			if nearest ~= nil and flat(beyond - nearest.Position).Magnitude < 5 then
				continue
			end
			return press(bot, slot, beyond)
		end
	end
	return false
end

-- ------------------------------------------------------------------ Ariadne

-- Planar distance from `p` to the segment a -> b (AriadneLogic.distance_to_segment).
local function distanceToSegment(p: Vector3, a: Vector3, b: Vector3): number
	local ab = flat(b - a)
	local ap = flat(p - a)
	local l2 = ab:Dot(ab)
	local t = if l2 > 1e-6 then math.clamp(ap:Dot(ab) / l2, 0, 1) else 0
	return (ap - ab * t).Magnitude
end

local function cross2(ox: number, oz: number, px: number, pz: number, qx: number, qz: number): number
	return (px - ox) * (qz - oz) - (pz - oz) * (qx - ox)
end

-- Whether the planar path p -> q crosses the segment a -> b (AriadneLogic.path_crosses): the crossing point
-- or nil.
local function pathCrosses(p: Vector3, q: Vector3, a: Vector3, b: Vector3): Vector3?
	if flat(q - p).Magnitude < 1e-4 then
		return nil
	end
	local d1 = cross2(a.X, a.Z, b.X, b.Z, p.X, p.Z)
	local d2 = cross2(a.X, a.Z, b.X, b.Z, q.X, q.Z)
	local d3 = cross2(p.X, p.Z, q.X, q.Z, a.X, a.Z)
	local d4 = cross2(p.X, p.Z, q.X, q.Z, b.X, b.Z)
	if ((d1 > 0 and d2 < 0) or (d1 < 0 and d2 > 0)) and ((d3 > 0 and d4 < 0) or (d3 < 0 and d4 > 0)) then
		local t = d1 / (d1 - d2)
		local hit = p:Lerp(q, t)
		return Vector3.new(hit.X, Config.Arena.FloorY, hit.Z)
	end
	return nil
end

-- Spindle: build a web between her and the fight (or round the contested orb in a lull): each new spindle goes
-- near the point 60% of the way to her target, where it strings threads to the ones already planted (6-17
-- studs from them) without crowding one (4 studs). A full web is only rebuilt once the fight has left it.
function Plans.Spindle(bot, slot, plan, definition, ctx): boolean
	local now = os.clock()
	if now - bot.SpindleAt < 2 or not willing(bot) then
		return false
	end
	local me = botPosition(bot)
	local goal = nil
	local target = ctx.Target
	if target ~= nil and not isObjective(target.Model) and target.Distance <= 34 then
		goal = me:Lerp(target.Position, if target.Distance > 10 then 0.6 else 0.4)
	elseif ctx.Orb ~= nil and ctx.Orb.Distance <= 30 then
		goal = ctx.Orb.Position
	end
	if goal == nil then
		return false
	end
	local link = definition.Spindle.Link
	local maxCount = definition.Spindle.Max
	local posts = call("Ariadne", "Spindles", {}, bot.Model)
	if #posts >= maxCount then
		-- the web still holds the fight: leave it
		for _, s in posts do
			if flat(s.Position - goal).Magnitude < 14 then
				return false
			end
		end
	end
	local best, bestScore = nil, -INF
	local first = if #posts >= maxCount then 2 else 1
	for i = 0, 9 do
		local angle = 2 * math.pi * i / 10 + randf() * 0.4
		local p = goal + Vector3.new(math.cos(angle), 0, math.sin(angle)) * (if i == 0 then 0 else 6)
		if flat(p - me).Magnitude > plan.Range then
			p = me + unit(p - me) * plan.Range
		end
		local score = -flat(p - goal).Magnitude * 0.4
		for index = first, #posts do
			local d = flat(posts[index].Position - p).Magnitude
			if d < 4 then
				score -= 8
			elseif d >= 6 and d <= link - 1 then
				score += 4
			end
		end
		if score > bestScore then
			best, bestScore = p, score
		end
	end
	if best == nil or not press(bot, slot, best) then
		return false
	end
	bot.SpindleAt = now
	return true
end

-- Snap: as soon as an enemy is touching one of her threads.
function Plans.Snap(bot, slot, _plan, definition, ctx): boolean
	local reach = definition.Snap.Reach + hitbox() * 0.5 - 0.2
	for _, t in call("Ariadne", "ThreadsOf", {}, bot.Model) do
		for _, enemy in ctx.Enemies do
			if distanceToSegment(enemy.Position, t.PA, t.PB) <= reach then
				return press(bot, slot, botPosition(bot))
			end
		end
	end
	return false
end

-- Reel: a diver on her or a ranged ally, an enemy her pull would drag across a thread, or a weak one in reach.
function Plans.Reel(bot, slot, plan, definition, ctx): boolean
	local me = botPosition(bot)
	local pick = divedAlly(bot, ctx.Enemies, ctx.Allies, 9)
	if pick ~= nil and pick.Distance > plan.Range then
		pick = nil
	end
	if pick == nil then
		local threads = call("Ariadne", "ThreadsOf", {}, bot.Model)
		for _, enemy in ctx.Enemies do
			if enemy.Distance > plan.Range or enemy.Distance < 7 then
				continue
			end
			local pulled = enemy.Position + unit(me - enemy.Position) * definition.Reel.Distance
			for _, t in threads do
				if pathCrosses(enemy.Position, pulled, t.PA, t.PB) ~= nil then
					pick = enemy
					break
				end
			end
			if pick ~= nil then
				break
			end
		end
	end
	if pick == nil and ctx.Target ~= nil and ctx.Target.Distance <= plan.Range and ctx.Target.Health < 0.35
		and not isObjective(ctx.Target.Model)
	then
		pick = ctx.Target
	end
	if pick == nil or not willing(bot) then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, pick), aimCallable(bot, definition, pick))
end

-- Labyrinth: two or more enemies inside the ring's reach, or a melee diver right on her.
function Plans.Labyrinth(bot, slot, plan, _definition, ctx): boolean
	local near = countNear(ctx.Enemies, botPosition(bot), plan.Radius)
	local diver = false
	for _, enemy in ctx.Enemies do
		if enemy.Melee and enemy.Distance <= 6 then
			diver = true
		end
	end
	if (near < 2 and not diver) or not willing(bot) then
		return false
	end
	return press(bot, slot, botPosition(bot))
end

-- Silk Swing: threatened and hurt, zip to the spindle farthest from the enemy (else simply away).
function Plans.Swing(bot, slot, plan, definition, ctx): boolean
	local nearest = nearestOf(ctx)
	if nearest == nil or nearest.Distance > 9 or ctx.Health > plan.Below or not willing(bot) then
		return false
	end
	local me = botPosition(bot)
	local best, bestGain = nil, 4
	local swingRange = if type(definition.Dash.Swing) == "table" then definition.Dash.Swing.Range else definition.Dash.Distance
	for _, s in call("Ariadne", "Spindles", {}, bot.Model) do
		local reach = flat(s.Position - me).Magnitude
		if reach > swingRange - 1 or reach < 6 then
			continue
		end
		local gain = flat(s.Position - nearest.Position).Magnitude - nearest.Distance
		if gain > bestGain then
			best, bestGain = s.Position, gain
		end
	end
	return press(bot, slot, best or awayPoint(bot, ctx.Enemies, definition.Dash.Distance))
end

-- ------------------------------------------------------------------ Oren

-- Riposte: an enemy melee winding up on him (Casting, in reach) or a shot about to land; else, now and then in
-- a close melee trade.
function Plans.Riposte(bot, slot, _plan, _definition, ctx): boolean
	local shot, shotTime = incoming(bot, 0.35)
	local nearest = nearestOf(ctx)
	local winding = nearest ~= nil and nearest.Distance < 7 and has(nearest.Model, "Casting")
	if (shot ~= nil and shotTime > 0.05) or winding then
		if randf() > bot.Difficulty.Dodge + 0.15 then
			return false
		end
		return press(bot, slot, if shot ~= nil then shot.Position else nearest.Position)
	end
	if nearest ~= nil and nearest.Distance < 5 and randf() < 0.035 * bot.Difficulty.Skill then
		return press(bot, slot, nearest.Position)
	end
	return false
end

-- Ink Lunge: dive through the target (the lunge cuts everyone on the way) from a few studs out.
function Plans.InkLunge(bot, slot, plan, _definition, ctx): boolean
	local target = ctx.Target
	if target == nil or isObjective(target.Model) then
		return false
	end
	if target.Distance > plan.Range or target.Distance < plan.MinRange or ctx.Health < 0.3 or not willing(bot) then
		return false
	end
	local me = botPosition(bot)
	-- aim a little past them so the lunge carries through
	return press(bot, slot, target.Position + unit(target.Position - me) * 3)
end

-- The lunge's recast: hurt and pressed in, snap back to the ink copy (where it started).
local function orenRecast(bot, ctx): boolean
	local recast = recastOf(bot, "Q")
	if recast == nil or os.clock() > recast.Until then
		return false
	end
	local nearest = nearestOf(ctx)
	local me = botPosition(bot)
	local pressed = nearest ~= nil and nearest.Distance < 8 and (ctx.Health < 0.35 or countNear(ctx.Enemies, me, 9) >= 3)
	if not pressed or flat(recast.Origin - me).Magnitude < 4 or not willing(bot) then
		return false
	end
	return press(bot, "Q", recast.Origin)
end

-- Seal: the nearest-to-aim enemy in reach carrying 3 strokes, or strokes enough to finish them.
function Plans.Seal(bot, slot, _plan, definition, ctx): boolean
	local settings = definition.Seal
	local reach = settings.Range + hitbox() * 0.5 - 0.3
	local oren = champion("Oren")
	local maxStrokes = 3
	if oren then
		local declared = oren.MAX_STROKES or oren.MaxStrokes
		if type(declared) == "function" then
			declared = guarded(oren, "OrenService", "MaxStrokes", 3)
		end
		if type(declared) == "number" then
			maxStrokes = declared
		end
	end
	for _, enemy in ctx.Enemies do
		if enemy.Distance > reach or isObjective(enemy.Model) then
			continue
		end
		local count = call("Oren", "Strokes", 0, enemy.Model)
		if type(count) ~= "number" or count <= 0 then
			continue
		end
		local lethal = hitPoints(enemy.Model) <= settings.DamagePerStroke * count
		if count >= maxStrokes or lethal then
			return press(bot, slot, enemy.Position)
		end
	end
	return false
end

-- Final Calligraphy: two or more enemies in reach, or a weak one to finish.
function Plans.Final(bot, slot, plan, _definition, ctx): boolean
	local me = botPosition(bot)
	local near = 0
	local weak = false
	for _, enemy in ctx.Enemies do
		if isObjective(enemy.Model) then
			continue
		end
		if flat(enemy.Position - me).Magnitude <= plan.Range - 1 then
			near += 1
			weak = weak or hitPoints(enemy.Model) <= 22
		end
	end
	if (near < 2 and not weak) or not willing(bot) then
		return false
	end
	return press(bot, slot, if ctx.Target ~= nil then ctx.Target.Position else me)
end

-- Ink Step: hurt with an enemy on him, blink away (the pool slows the chase); or close on a fleeing weak target.
function Plans.InkStep(bot, slot, plan, definition, ctx): boolean
	local reach = definition.Dash.Distance
	local nearest = nearestOf(ctx)
	if nearest ~= nil and ctx.Health < plan.Below and nearest.Distance < 9 then
		return willing(bot) and press(bot, slot, awayPoint(bot, ctx.Enemies, reach))
	end
	local target = ctx.Target
	if target ~= nil and target.Health < 0.45 and target.Distance > 9 and target.Distance < 16
		and not isObjective(target.Model) and willing(bot)
	then
		return press(bot, slot, target.Position)
	end
	return false
end

-- ------------------------------------------------------------------ Khepri

-- Sandwall: across a diver's way to a soft ally, or across a shooter's lane onto a low one (the wall rises
-- square to his aim, so only when he stands roughly behind that line), or across a shot about to hit him.
function Plans.Sandwall(bot, slot, plan, _definition, ctx): boolean
	local me = botPosition(bot)
	local reach = plan.Range
	local function place(point: Vector3, across: Vector3): boolean
		local aim = flat(point - me)
		if aim.Magnitude < 3 or aim.Magnitude > reach then
			return false
		end
		-- the wall's face is square to his aim: it blocks `across` (the threat's way) when they line up
		return math.abs(aim.Unit:Dot(unit(across))) > 0.6
	end
	local diver = divedAlly(bot, ctx.Enemies, ctx.Allies, 10)
	if diver ~= nil then
		for _, ally in ctx.Allies do
			if not ally.Melee and flat(diver.Position - ally.Position).Magnitude <= 10 then
				local mid = diver.Position:Lerp(ally.Position, 0.45)
				if place(mid, ally.Position - diver.Position) and willing(bot) then
					return press(bot, slot, mid)
				end
			end
		end
	end
	for _, ally in ctx.Allies do
		if ally.Health >= 0.45 then
			continue
		end
		for _, enemy in ctx.Enemies do
			if enemy.Melee or flat(enemy.Position - ally.Position).Magnitude > 40 then
				continue
			end
			local point = ally.Position + unit(enemy.Position - ally.Position) * 5
			if place(point, ally.Position - enemy.Position) and willing(bot) then
				return press(bot, slot, point)
			end
		end
	end
	local shot, shotTime = incoming(bot, 0.8)
	if shot ~= nil and shotTime > 0.25 and randf() < bot.Difficulty.Dodge then
		local toward = unit(shot.Position - me)
		return press(bot, slot, me + toward * 4)
	end
	return false
end

-- Dune Shell: hurt with enemies on him, or allies by him under fire.
function Plans.DuneShell(bot, slot, _plan, definition, ctx): boolean
	local me = botPosition(bot)
	local radius = definition.DuneShell.Radius
	local close = countNear(ctx.Enemies, me, 10)
	local focused = (ctx.Health < 0.7 and close >= 1) or close >= 2
	local covered = 0
	for _, ally in ctx.Allies do
		if ally.Distance <= radius and ally.Health < 0.6 and countNear(ctx.Enemies, ally.Position, 12) >= 1 then
			covered += 1
		end
	end
	if not (focused or covered >= 1) or not willing(bot) then
		return false
	end
	return press(bot, slot, me + bot.Facing)
end

-- Rolling Sun: through a line of two or more enemies, or onto a diver to peel it off a soft ally.
function Plans.RollingSun(bot, slot, plan, definition, ctx): boolean
	local me = botPosition(bot)
	local reach = plan.Range
	local corridor = definition.RollingSun.Radius + 1
	for _, enemy in ctx.Enemies do
		if enemy.Distance > reach or isObjective(enemy.Model) then
			continue
		end
		local way = unit(enemy.Position - me)
		local lined = 0
		for _, other in ctx.Enemies do
			local off = flat(other.Position - me)
			local along = off:Dot(way)
			if along > -1 and along < reach and (off - way * along).Magnitude <= corridor then
				lined += 1
			end
		end
		if lined >= 2 and willing(bot) then
			return press(bot, slot, enemy.Position)
		end
	end
	local diver = divedAlly(bot, ctx.Enemies, ctx.Allies, 8)
	if diver ~= nil and diver.Distance <= reach * 0.8 and ctx.Health > 0.3 and willing(bot) then
		return press(bot, slot, diver.Position)
	end
	return false
end

-- While he rolls: steer the ball at the nearest enemy ahead (else the target), as a player's cursor would.
local function steerRoll(bot, ctx)
	local me = botPosition(bot)
	local heading = facingOf(bot.Model)
	local best, bestD = nil, INF
	for _, enemy in ctx.Enemies do
		local off = flat(enemy.Position - me)
		if off.Magnitude < 1 or off.Unit:Dot(heading) < 0.2 then
			continue
		end
		if off.Magnitude < bestD then
			best, bestD = enemy, off.Magnitude
		end
	end
	if best == nil then
		best = ctx.Target
	end
	if best ~= nil then
		call("Khepri", "Steer", nil, bot.Model, best.Position)
	end
end

-- Sand Surge: into an enemy healer (or a diver on a soft ally) a few studs out, carrying them off; else now
-- and then to close on a weak target.
function Plans.SandSurge(bot, slot, _plan, definition, ctx): boolean
	local reach = definition.Dash.Distance
	for _, enemy in ctx.Enemies do
		if enemy.Distance >= 2.5 and enemy.Distance <= reach and enemy.Lane == "Healer" and willing(bot) then
			return press(bot, slot, enemy.Position)
		end
	end
	local diver = divedAlly(bot, ctx.Enemies, ctx.Allies, 8)
	if diver ~= nil and diver.Distance >= 2 and diver.Distance <= reach and willing(bot) then
		return press(bot, slot, diver.Position)
	end
	local target = ctx.Target
	if target ~= nil and target.Health < 0.4 and target.Distance > 4 and target.Distance <= reach
		and not isObjective(target.Model) and randf() < 0.3 and willing(bot)
	then
		return press(bot, slot, target.Position)
	end
	return false
end

-- ------------------------------------------------------------------ Skadi

-- A melee enemy (not her owl or anyone's summon) within `reach` of the bot, nearest first; or nil.
local function diverOn(_bot, ctx, reach: number)
	for _, enemy in ctx.Enemies do
		if enemy.Melee and enemy.Distance <= reach and not isSummon(enemy.Model) then
			return enemy
		end
	end
	return nil
end

-- Frost Javelin: from range she holds the charge to full (it flies 50% further and pierces); pressed by a
-- diver, or close, she taps; a primed javelin (Avalanche Step) goes at once. The hold is a ChargeStart
-- (SkadiService.BeginCharge), the release a press.
function Plans.Javelin(bot, slot, plan, definition, ctx): boolean
	local target = ctx.Target
	local model = bot.Model
	local j = definition.Javelin
	local charging = call("Skadi", "Charging", false, model) == true
	if target == nil or target.Distance > j.ChargedRange - 2 then
		return charging
	end
	local pressed = diverOn(bot, ctx, 9) ~= nil
	local wantFull = not pressed and (target.Distance > 15 or target.Distance > plan.Range)
	if charging then
		local held = call("Skadi", "ChargeOf", 0, model)
		if held >= 0.999 or pressed or (not wantFull and target.Distance <= plan.Range) then
			return press(bot, slot, aimAt(bot, definition, target), aimCallable(bot, definition, target))
		end
		return true -- keep holding
	end
	if call("Skadi", "Primed", false, model) == true or (not wantFull and target.Distance <= plan.Range) then
		return press(bot, slot, aimAt(bot, definition, target), aimCallable(bot, definition, target))
	end
	if BotService.LosChecksEnabled and not lineClear(botPosition(bot), target.Position, 0.5) then
		return false
	end
	return call("Skadi", "BeginCharge", false, nil, model, slot) == true
end

-- Frost Sentinel: no owl out and a target within reach of a perch: set the owl ~6 studs short of it, in sight
-- of it.
function Plans.Sentinel(bot, slot, plan, definition, ctx): boolean
	local target = ctx.Target
	if target == nil or isObjective(target.Model) or #call("Skadi", "OwlsOf", {}, bot.Model) > 0 then
		return false
	end
	local reach = definition.Sentinel.Reach
	if target.Distance > plan.Range + reach - 4 or not willing(bot) then
		return false
	end
	local me = botPosition(bot)
	local along = math.clamp(target.Distance - 6, 2, plan.Range - 0.5)
	local point = me + unit(target.Position - me) * along
	if BotService.LosChecksEnabled and not lineClear(point, target.Position, 0.3) then
		return false
	end
	return press(bot, slot, point)
end

-- Avalanche Step: a diver on her (or hurt with an enemy close): skate away -- the step goes away from the
-- cursor, so the aim point is the diver. It leaves ice behind her (the diver slides) and primes her next
-- javelin.
function Plans.Avalanche(bot, slot, _plan, _definition, ctx): boolean
	local diver = diverOn(bot, ctx, 7.5)
	local nearest = nearestOf(ctx)
	if diver == nil and (nearest == nil or nearest.Distance > 8 or ctx.Health > 0.4) then
		return false
	end
	local from = diver or nearest
	if randf() > bot.Difficulty.Dodge + 0.25 then
		return false
	end
	return press(bot, slot, from.Position)
end

-- Fimbulwinter: two or more enemies within the blizzard's reach of one point, or one locked down (frozen,
-- stunned, rooted) and hurt; aimed where they will be when the 1s channel ends.
function Plans.Fimbul(bot, slot, plan, definition, ctx): boolean
	if diverOn(bot, ctx, 6) ~= nil then
		return false -- the channel would be broken
	end
	local best, bestCount = nil, 0
	for _, enemy in ctx.Enemies do
		if enemy.Distance > plan.Range or isSummon(enemy.Model) then
			continue
		end
		local count = countNear(ctx.Enemies, enemy.Position, plan.Radius - 1)
		if (has(enemy.Model, "Frozen") or has(enemy.Model, "Stunned") or has(enemy.Model, "Rooted")) and enemy.Health < 0.5 then
			count += 1
		end
		if count > bestCount then
			best, bestCount = enemy, count
		end
	end
	if best == nil or bestCount < 2 or not willing(bot) then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, best), aimCallable(bot, definition, best))
end

-- Whether Skadi has her free re-glide open (the Godot SkadiService._glides entry): SkadiService.HasFreeGlide
-- (or FreeGlide) if it exposes one, else a Glides table keyed by model.
local function freeGlide(model: Model): boolean
	local skadi = champion("Skadi")
	if not skadi then
		return false
	end
	for _, method in { "HasFreeGlide", "FreeGlide" } do
		if type(skadi[method]) == "function" then
			return guarded(skadi, "SkadiService", method, false, model) == true
		end
	end
	local glides = skadi.Glides
	return type(glides) == "table" and glides[model] ~= nil
end

-- Glide: hurt with an enemy close: skate away (from ice: far, and the free re-glide follows); now and then off
-- ice onto her own ice to reposition.
function Plans.Glide(bot, slot, plan, definition, ctx): boolean
	local nearest = nearestOf(ctx)
	if nearest == nil then
		return false
	end
	local free = freeGlide(bot.Model)
	local threatened = nearest.Distance < 9 and (ctx.Health < plan.Below or free or diverOn(bot, ctx, 6) ~= nil)
	if not threatened or not willing(bot) then
		return false
	end
	return press(bot, slot, awayPoint(bot, ctx.Enemies, definition.Dash.Distance))
end

-- ------------------------------------------------------------------ Lyra

-- Allies (the bot too) within `radius` of `point` below `below` health.
local function hurtNear(bot, ctx, point: Vector3, radius: number, below: number): number
	local n = 0
	local candidates = table.clone(ctx.Allies)
	table.insert(candidates, selfSeen(bot))
	for _, ally in candidates do
		if ally.Health < below and flat(ally.Position - point).Magnitude <= radius then
			n += 1
		end
	end
	return n
end

-- Note Shot: preferably an enemy standing within the bounce reach of a hurt ally (the note heals them), else
-- the target.
function Plans.NoteShot(bot, slot, plan, definition, ctx): boolean
	local reach = (if type(definition.NoteBounce) == "table" then definition.NoteBounce.Range else 0) - 1.5
	local best, bestScore = nil, INF
	for _, enemy in ctx.Enemies do
		if enemy.Distance > plan.Range or isSummon(enemy.Model) then
			continue
		end
		local score = enemy.Distance
		for _, ally in ctx.Allies do
			if ally.Health < 0.9 and flat(ally.Position - enemy.Position).Magnitude <= reach then
				score -= 20 * (1 - ally.Health) + 8
				break
			end
		end
		if BotService.LosChecksEnabled and not lineClear(botPosition(bot), enemy.Position, 0.5) then
			score += 30
		end
		if score < bestScore then
			best, bestScore = enemy, score
		end
	end
	if best == nil then
		best = ctx.Target
	end
	if best == nil or best.Distance > plan.Range then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, best), aimCallable(bot, definition, best))
end

-- Chorus: two or more of them hurt inside its reach, or one badly hurt, or herself with an enemy on her.
function Plans.Chorus(bot, slot, _plan, definition, ctx): boolean
	if call("Lyra", "Singing", false, bot.Model) == true then
		return false
	end
	local r = definition.Chorus.Radius - 1
	local me = botPosition(bot)
	local hurt = hurtNear(bot, ctx, me, r, 0.85)
	local bad = hurtNear(bot, ctx, me, r, 0.5)
	local nearest = nearestOf(ctx)
	local pressed = ctx.Health < 0.6 and nearest ~= nil and nearest.Distance < 14
	if (hurt < 2 and bad < 1 and not pressed) or not willing(bot) then
		return false
	end
	return press(bot, slot, me + bot.Facing * 3)
end

-- Crescendo: the melee ally who has engaged (an enemy on them), else any ally fighting; aimed at their feet.
function Plans.Crescendo(bot, slot, plan, _definition, ctx): boolean
	local best = nil
	for _, ally in ctx.Allies do
		if ally.Distance > plan.Range or ally.Health < 0.25 then
			continue
		end
		if countNear(ctx.Enemies, ally.Position, 7) == 0 then
			continue
		end
		if ally.Melee then
			best = ally
			break
		end
		if best == nil then
			best = ally
		end
	end
	if best == nil or not willing(bot) then
		return false
	end
	return press(bot, slot, best.Position)
end

-- Discord: an enemy diving her (within Range), or a melee one on a ranged ally beside her and inside the
-- cone's reach.
function Plans.Discord(bot, slot, plan, definition, ctx): boolean
	local coneRange = definition.Cone.Range - 1
	local pick = nil
	for _, enemy in ctx.Enemies do
		if isSummon(enemy.Model) then
			continue
		end
		if enemy.Distance <= plan.Range then
			pick = enemy
			break
		end
		if enemy.Distance <= coneRange and enemy.Melee then
			for _, ally in ctx.Allies do
				if not ally.Melee and flat(enemy.Position - ally.Position).Magnitude <= 7 then
					pick = enemy
					break
				end
			end
		end
		if pick ~= nil then
			break
		end
	end
	if pick == nil or not willing(bot) then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, pick), aimCallable(bot, definition, pick))
end

-- Grand Finale: a teamfight round her (2+ enemies and an ally inside, someone hurt) or two of them low; not
-- with a diver on her (a stun would break the channel) unless she is low anyway.
function Plans.Finale(bot, slot, plan, _definition, ctx): boolean
	local me = botPosition(bot)
	local r = plan.Radius
	if diverOn(bot, ctx, 4.5) ~= nil and ctx.Health > 0.3 then
		return false
	end
	local enemies = countNear(ctx.Enemies, me, r)
	local allies = countNear(ctx.Allies, me, r)
	local low = hurtNear(bot, ctx, me, r, 0.45)
	local hurt = hurtNear(bot, ctx, me, r, 0.7)
	local teamfight = enemies >= 2 and allies >= 1 and hurt >= 1
	if not (teamfight or (low >= 2 and enemies >= 1)) or not willing(bot) then
		return false
	end
	return press(bot, slot, me + bot.Facing * 3)
end

-- Whether an ally is caught: rooted, frozen, stunned, in an enemy Khepri's sinkhole or inside an enemy
-- Ariadne's ring.
local function trapped(bot, ally): boolean
	local model = ally.Model
	if has(model, "Rooted") or has(model, "Frozen") or has(model, "Stunned") then
		return true
	end
	local position = positionOf(model)
	for _, pit in call("Khepri", "Pits", {}) do
		if valid(pit.Caster) and teamOf(pit.Caster) ~= bot.Team and flat(position - pit.Position).Magnitude <= pit.Radius then
			return true
		end
	end
	for enemy, record in CombatService.GetCombatants() do
		if record.ChampionId ~= "Ariadne" or record.TeamId == bot.Team then
			continue
		end
		for _, ring in call("Ariadne", "LabyrinthsOf", {}, enemy) do
			if flat(position - ring.Center).Magnitude <= ring.Radius then
				return true
			end
		end
	end
	return false
end

-- Who a Waltz cast at `aimPoint` swaps with (LyraLogic.WaltzPartner), or nil.
local function waltzPartner(bot, origin: Vector3, aimPoint: Vector3, definition): Model?
	local partner = logicCall("Lyra", "WaltzPartner", nil, bot.Model, origin, aimPoint, definition)
	return if typeof(partner) == "Instance" then partner :: Model else nil
end

-- Waltz: swap places with a trapped ally under fire or a dying one (while she is the healthier), or waltz off
-- when dived and low -- away from the enemies, or into a swap with a healthy ally that takes her out of it.
function Plans.Waltz(bot, slot, plan, definition, ctx): boolean
	local w = definition.Waltz
	local me = botPosition(bot)
	local nearest = nearestOf(ctx)
	if ctx.Health > 0.5 and (nearest == nil or nearest.Distance > 5) then
		for _, ally in ctx.Allies do
			if ally.Distance > w.Range - 1 or isSummon(ally.Model) then
				continue
			end
			if countNear(ctx.Enemies, ally.Position, 8) == 0 then
				continue
			end
			if (trapped(bot, ally) and ally.Health < 0.8) or ally.Health < 0.3 then
				local at = positionOf(ally.Model)
				if waltzPartner(bot, me, at, definition) == ally.Model and willing(bot) then
					return press(bot, slot, at)
				end
			end
		end
	end
	if nearest == nil or ctx.Health > plan.Below or nearest.Distance > 7 or not willing(bot) then
		return false
	end
	local reach = definition.Dash.Distance
	local away = awayPoint(bot, ctx.Enemies, reach)
	for _, turn in { 0, 35, -35, 70, -70 } do
		local point = me + rotateY(away - me, turn)
		local partner = waltzPartner(bot, me, point, definition)
		if partner == nil or (healthOf(partner) > 0.6 and flat(positionOf(partner) - nearest.Position).Magnitude > 9) then
			return press(bot, slot, point)
		end
	end
	return false
end

-- ------------------------------------------------------------------ Tamamo

-- Tamamo's tails (TamamoLogic.tails) and what a definition costs in them (TamamoLogic.cost).
local function tails(model: Model): number
	local n = model:GetAttribute("Tails")
	return if typeof(n) == "number" then n else 0
end

local function tailCost(definition): number
	return definition.Tails or 0
end

-- Whether Tamamo can spend `cost` tails now: she keeps enough for the Shrine Gates while R is ready, unless
-- escaping.
local function tailsOk(bot, cost: number, escaping: boolean?): boolean
	local have = tails(bot.Model)
	if have < cost then
		return false
	end
	if escaping then
		return true
	end
	return not readySlot(bot, "R") or have - cost >= tailCost(definitionOf(bot, "R"))
end

-- The distance from `point` to the nearest enemy (INF with none).
local function enemyGap(enemies, point: Vector3): number
	local best = INF
	for _, enemy in enemies do
		best = math.min(best, flat(enemy.Position - point).Magnitude)
	end
	return best
end

-- Kitsune-bi: the lanterns by the target (or the enemy in range) when it is within Range; they fire after
-- Delay at whoever is nearest each lantern, so the aim only needs to be close.
function Plans.KitsuneBi(bot, slot, plan, definition, ctx): boolean
	if not tailsOk(bot, tailCost(definition)) or not willing(bot) then
		return false
	end
	local target = ctx.Target
	if target == nil or target.Distance > plan.Range or isObjective(target.Model) then
		target = nil
		for _, enemy in ctx.Enemies do
			if enemy.Distance <= plan.Range then
				target = enemy
				break
			end
		end
	end
	if target == nil then
		return false
	end
	local delay = if type(definition.Lanterns) == "table" then definition.Lanterns.Delay or 0 else 0
	return press(bot, slot, wobble(bot, predict(bot, target, delay * 0.5, 0)))
end

-- Mirror Fox: an enemy close and no clone out: send the copy running off to a side (a little forward).
function Plans.MirrorFox(bot, slot, plan, definition, ctx): boolean
	if call("Tamamo", "CloneOf", nil, bot.Model) ~= nil or not tailsOk(bot, tailCost(definition)) then
		return false
	end
	local nearest = nearestOf(ctx)
	if nearest == nil or nearest.Distance > plan.Range or not willing(bot) then
		return false
	end
	local me = botPosition(bot)
	local toward = unit(nearest.Position - me)
	local side = Vector3.new(-toward.Z, 0, toward.X) * (if randf() < 0.5 then 1 else -1)
	return press(bot, slot, me + unit(side + toward * 0.4) * definition.MirrorFox.Run)
end

-- Fox Mask Charm: on a melee enemy closing on her, else on a weak target in reach (walk it into her fire).
function Plans.FoxMask(bot, slot, plan, definition, ctx): boolean
	if not tailsOk(bot, tailCost(definition)) then
		return false
	end
	local target = diverOn(bot, ctx, plan.Range)
	local weak = ctx.Target
	if target == nil and weak ~= nil and weak.Health < 0.35 and weak.Distance <= plan.Range and not isObjective(weak.Model) then
		target = weak
	end
	if target == nil or not willing(bot) then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, target), aimCallable(bot, definition, target))
end

-- Swap Step: hurt (or dived) with an enemy close: trade places with her clone when it stands further from the
-- enemies than she does, else (no clone) hop away.
function Plans.SwapStep(bot, slot, plan, definition, ctx): boolean
	local nearest = nearestOf(ctx)
	if nearest == nil or nearest.Distance > 9 then
		return false
	end
	if not (ctx.Health < plan.Below or diverOn(bot, ctx, 5) ~= nil) or not willing(bot) then
		return false
	end
	if not tailsOk(bot, tailCost(definition), true) then
		return false
	end
	local clone = call("Tamamo", "CloneOf", nil, bot.Model)
	if typeof(clone) == "Instance" then
		local at = positionOf(clone)
		if enemyGap(ctx.Enemies, at) > enemyGap(ctx.Enemies, botPosition(bot)) + 2 then
			return press(bot, slot, at)
		end
		return false -- the swap would put her nearer them
	end
	return press(bot, slot, awayPoint(bot, ctx.Enemies, definition.Dash.Distance))
end

-- Hundred Shrine Gates: two or more enemies in the corridor toward the target, or the target within 18; then
-- she walks down the corridor for the refunds (tamamoGatesGoal).
function Plans.ShrineGates(bot, slot, _plan, definition, ctx): boolean
	if tails(bot.Model) < tailCost(definition) then
		return false
	end
	local target = ctx.Target
	if target == nil or isObjective(target.Model) or target.Distance > 24 then
		return false
	end
	local g = definition.Gates
	local me = botPosition(bot)
	local dir = unit(target.Position - me)
	local side = Vector3.new(-dir.Z, 0, dir.X)
	local inside = 0
	for _, enemy in ctx.Enemies do
		local rel = flat(enemy.Position - me)
		local along = rel:Dot(dir)
		if along >= 0 and along <= g.Length and math.abs(rel:Dot(side)) <= g.Width * 0.5 + 0.5 then
			inside += 1
		end
	end
	if not (inside >= 2 or target.Distance <= 18) or not willing(bot) then
		return false
	end
	return press(bot, slot, aimAt(bot, definition, target), aimCallable(bot, definition, target))
end

-- While her corridor stands and she has gates ahead, she runs down its centre line (each gate refunds a tail).
local function tamamoGatesGoal(bot, goal: Vector3): Vector3
	local me = flat(botPosition(bot))
	for _, e in call("Tamamo", "Corridors", {}) do
		if e.Caster ~= bot.Model then
			continue
		end
		local dir = unit(e.Direction)
		local rel = me - flat(e.Origin)
		local along = rel:Dot(dir)
		if along > e.Length - 1 or along < -3 then
			continue
		end
		local side = Vector3.new(-dir.Z, 0, dir.X)
		local lateral = rel:Dot(side)
		return unit(dir - side * math.clamp(lateral * 0.35, -1, 1) + goal * 0.15, dir)
	end
	return goal
end

-- ------------------------------------------------------------------ thinking and moving

local cohesionTargetBias -- forward

-- The enemy the bot fights: melee take the nearest (preferring the soft and the squishy), ranged and healers
-- the most hurt in reach, then the nearest; teammates' targets are focused. With cohesion, an enemy on the
-- bot's healer is peeled off it, a rogue diver keeps to its dive target, and a hurt bot prefers enemies near
-- its own team. Melee and ranged go for the centre orb (`orb`, while it is up) when it is clearly nearer than
-- any enemy.
local function chooseTarget(bot, enemies, orb, ctx)
	local focused: { [Model]: number } = {}
	for _, other in bots do
		if other ~= bot and other.Team == bot.Team and valid(other.Target) then
			focused[other.Target] = (focused[other.Target] or 0) + 1
		end
	end
	local best, bestScore = nil, INF
	local isShooter = BotService.LosChecksEnabled and shooter(bot)
	local me = botPosition(bot)
	for _, enemy in enemies do
		local score = enemy.Distance + enemy.Health * (if bot.Lane == "Melee" then 8 else 22)
		score -= (focused[enemy.Model] or 0) * 9
		if isSummon(enemy.Model) then -- an enemy's summon (Skadi's owl): worth breaking when it is close
			score += if enemy.Distance > 10 then 10 else 3
		end
		if not enemy.Melee then
			score -= 3
		end
		-- a mechanic add the fight says to kill first (attribute BotFocus: Achlys' mourners, Erebus' heralds)
		-- (2026-12-24: -25 lost to distance: mourners rise at the arena edge, 40+ studs off, and lived all fight)
		if enemy.Model:GetAttribute("BotFocus") == true then
			score -= 70
		end
		for _, status in DISABLED do
			if has(enemy.Model, status) then
				score -= 4
				break
			end
		end
		-- stick to the current target unless something is clearly better
		if bot.Target == enemy.Model then
			score -= 6
		end
		-- shooters prefer an enemy they can actually hit
		if isShooter and not lineClear(me, enemy.Position, 0.5) then
			score += 25
		end
		if BotService.CohesionEnabled then
			score += cohesionTargetBias(bot, enemy, ctx)
		end
		if score < bestScore then
			best, bestScore = enemy, score
		end
	end
	if orb ~= nil and bot.Lane ~= "Healer" then
		local orbScore = orb.Distance + 14 - (focused[orb.Model] or 0) * 6 - (if bot.Target == orb.Model then 6 else 0)
		-- a lull in the fight: no enemy within 18 studs; or the orb nearly broken: contest it
		local nearestEnemy = if enemies[1] then enemies[1].Distance else INF
		if nearestEnemy > 18 then
			orbScore -= 12
		end
		if orb.Health < 0.4 then
			orbScore -= 10
		end
		if orbScore < bestScore then
			best = orb
		end
	end
	return best
end

-- Cohesion's adjustments to an enemy's target score (lower is preferred).
cohesionTargetBias = function(bot, enemy, ctx): number
	local settings = Config.Bots.Cohesion
	local bias = 0
	local healer = ctx.Healer
	-- peel: an enemy on our healer
	if bot.Lane ~= "Healer" and healer ~= nil and flat(enemy.Position - healer.Position).Magnitude <= settings.HealerPeelRadius then
		bias -= 14
	end
	-- a rogue dive keeps to its target
	if bot.RogueUntil > os.clock() and enemy.Model == bot.RogueTarget then
		bias -= 30
	end
	-- hurt: don't chase the far ones, fight what comes to the team
	local anchor = ctx.Anchor
	if bot.Lane ~= "Healer" and anchor ~= nil and (ctx.Health or 1) < settings.LowHealth then
		bias += math.max(flat(enemy.Position - anchor).Magnitude - 15, 0) * 0.8
	end
	return bias
end

local function decide(bot, ctx)
	local model = bot.Model
	if has(model, "Casting") or has(model, "Dashing") or bot.Casting ~= nil or bot.BeatPress ~= nil then
		return
	end
	for _, status in LOCKED do
		if has(model, status) then
			return
		end
	end
	local burrowed = has(model, "Burrowed")
	local silenced = has(model, "Silenced")
	if bot.ChampionId == "Oren" and not silenced and orenRecast(bot, ctx) then
		return
	end
	local rolling = call("Khepri", "Rolling", nil, model)
	if rolling == nil then
		rolling = bot.ChampionId == "Khepri" and has(model, "Rolling")
	end
	if rolling == true then
		steerRoll(bot, ctx)
		return
	end
	local order = {}
	for index, slot in CombatTypes.Slots do
		local plan = bot.Playbook[slot]
		if plan ~= nil then
			table.insert(order, { Slot = slot, Plan = plan, Priority = plan.Priority or PRIORITY[plan.Use] or 20, Index = index })
		end
	end
	table.sort(order, function(a, b)
		if a.Priority ~= b.Priority then
			return a.Priority < b.Priority
		end
		return a.Index < b.Index
	end)
	for _, entry in order do
		local slot = entry.Slot
		local held = holding(bot, slot)
		local allowed = (not burrowed or held) and (not silenced or slot == "Primary" or held)
		if allowed and (held or readySlot(bot, slot)) then
			local definition = definitionOf(bot, slot)
			local plan = entry.Plan
			local intent = Intents[plan.Use]
			if next(definition) ~= nil and intent and intent(bot, slot, plan, definition, ctx) then
				return
			end
		end
	end
end

-- The preferred fighting distance from the target, by lane.
local function preferredRange(bot): number
	local primary = bot.Playbook.Primary or EMPTY
	if bot.Lane == "Melee" then
		return math.max((primary.Range or 5) - 1.5, 2.5)
	elseif bot.Lane == "Healer" then
		return 20
	end
	return (primary.Range or 30) * 0.55
end

-- A shooter whose target (in reach) is walled off strafes to a side, closing in a little, until it has a clear
-- shot: the side with sight from a step that way, else the one it was already taking (kept for a moment so it
-- does not dither). avoid then steers that round the cover.
local function seekSight(bot, ctx, goal: Vector3): Vector3
	local target = ctx.Target
	if target == nil or not shooter(bot) then
		return goal
	end
	local reach = ((bot.Playbook.Primary or EMPTY).Range or 30) + 6
	local me = botPosition(bot)
	if target.Distance > reach or lineClear(me, target.Position, 0.5) then
		bot.LosUntil = 0
		return goal
	end
	local toward = unit(target.Position - me)
	local side = Vector3.new(-toward.Z, 0, toward.X)
	local now = os.clock()
	if now >= bot.LosUntil or bot.LosSide == 0 then
		local right = lineClear(me + side * 5, target.Position, 0.5)
		local left = lineClear(me - side * 5, target.Position, 0.5)
		if right ~= left then
			bot.LosSide = if right then 1 else -1
		elseif bot.LosSide == 0 then
			bot.LosSide = bot.StrafeSign
		end
		bot.LosUntil = now + 1.2
	end
	local weight = if bot.Lane == "Healer" then 0.6 else 0.25 -- a healer keeps most of its own positioning
	return goal * weight + side * bot.LosSide * 1.2 + toward * 0.5
end

-- ------------------------------------------------------------------ cohesion

-- Where the bot keeps to: melee and ranged their healer (support), else (and the healer) the allies' centroid.
-- Nil with no allies.
local function anchorOf(bot, ctx): Vector3?
	local allies = ctx.Allies
	if #allies == 0 then
		return nil
	end
	if bot.Lane ~= "Healer" and ctx.Healer ~= nil then
		return flat(ctx.Healer.Position)
	end
	local centroid = Vector3.zero
	for _, ally in allies do
		centroid += flat(ally.Position)
	end
	return centroid / #allies
end

-- Going rogue: every RogueCheck a healthy melee or ranged bot with allies may roll its Rogue chance; then for
-- RogueDuration it dives (melee: onto the softest of the enemy backline) or flanks (ranged), ignoring its
-- leash, until the time is up, its dive target falls or it drops below RogueAbortHealth. At most once per
-- RogueCooldown.
local function updateRogue(bot, ctx)
	local settings = Config.Bots.Cohesion
	local now = os.clock()
	if bot.RogueUntil > now then
		local targetGone = not alive(bot.RogueTarget)
		if ctx.Health < settings.RogueAbortHealth or targetGone then
			bot.RogueUntil = 0
		end
		return
	end
	if bot.Lane == "Healer" or ctx.Anchor == nil or #ctx.Enemies == 0 or now < bot.NextRogueRoll then
		return
	end
	bot.NextRogueRoll = now + settings.RogueCheck
	if now < bot.RogueReadyAt or ctx.Health < settings.RogueMinHealth then
		return
	end
	if randf() >= (bot.Difficulty.Rogue or 0) then
		return
	end
	local duration = settings.RogueDuration
	bot.RogueUntil = now + rng:NextNumber(duration[1], duration[2])
	bot.RogueReadyAt = bot.RogueUntil + settings.RogueCooldown
	bot.RogueSide = if randf() < 0.5 then -1 else 1
	bot.Rogues += 1
	-- the dive target: the softest of their backline (a healer first), else the nearest
	local pick = ctx.Enemies[1]
	local best = INF
	for _, enemy in ctx.Enemies do
		if not enemy.Melee then
			local score = enemy.Health * 30 + enemy.Distance * 0.3 - (if enemy.Lane == "Healer" then 10 else 0)
			if score < best then
				best, pick = score, enemy
			end
		end
	end
	bot.RogueTarget = pick.Model
end

-- Team cohesion on the steering goal: a rogue bot dives or flanks; otherwise the bot regroups when outnumbered
-- nearby or hurt among enemies, and is pulled back toward its anchor past its leash.
local function cohere(bot, ctx, goal: Vector3): Vector3
	local anchor = ctx.Anchor
	if anchor == nil then
		return goal
	end
	local settings = Config.Bots.Cohesion
	local me = flat(botPosition(bot))
	local toAnchor = anchor - me
	local distance = toAnchor.Magnitude
	local discipline = bot.Difficulty.Discipline or 1
	local target = ctx.Target
	local hostile = target ~= nil and not isObjective(target.Model)
	if bot.Objective ~= nil and not hostile then
		return goal -- a world soldier marching on its objective is not leashed to its allies (a hero, say)
	end
	if bot.RogueUntil > os.clock() then
		if bot.Lane == "Ranged" and hostile then
			-- flank: swing round to the side of the target, at range, off the team's line
			local line = unit(target.Position - anchor)
			local side = Vector3.new(-line.Z, 0, line.X) * bot.RogueSide
			local spot = target.Position + unit(side * 0.8 - line * 0.3) * preferredRange(bot)
			return unit(spot - me) * 1.5 + goal * 0.3
		end
		return goal -- a melee dive: straight at its target, no leash
	end
	if bot.Lane == "Healer" then
		local healerLeash = settings.Leash.Healer
		if distance > healerLeash then
			goal += unit(toAnchor) * math.clamp((distance - healerLeash) / 8, 0, 1.5) * discipline
		end
		return goal
	end
	local allies = ctx.Allies
	local nearEnemies = countNear(ctx.Enemies, me, settings.LocalRadius)
	local nearAllies = countNear(allies, me, settings.LocalRadius) + 1
	local hurt = ctx.Health < settings.LowHealth and nearEnemies >= 2
	if (nearEnemies > nearAllies or hurt) and distance > settings.RegroupDistance then
		-- regroup: back to support, still sidestepping a little
		return unit(toAnchor) * 2 + goal * (1 - discipline) * 0.6
	end
	local leash = settings.Leash[bot.Lane] or 16
	if #ctx.Enemies > #allies + 1 then
		leash *= settings.OutnumberedLeash
	end
	local hard = settings.HardLeash
	if bot.Lane == "Melee" and hostile and target.Distance <= preferredRange(bot) + 3 and ctx.Health >= settings.LowHealth then
		leash = math.max(leash, hard * 0.85) -- in contact: let it fight
	end
	if distance > leash then
		local pull = math.clamp((distance - leash) / math.max(hard - leash, 1), 0, 1)
		goal += unit(toAnchor) * (0.4 + 2.2 * pull) * discipline
	end
	return goal
end

-- The storm's safe circle (Shared.Storm, the Godot ArenaStorm) from the ArenaEventService's round storm:
-- phase at server time `t`, radius at `t`, centre. Falls back to the same arithmetic when Shared.Storm is not
-- there. The storm table: { StartsAt, ClosedAt, StartRadius, EndRadius, Centre? }.
local function currentStorm(): any?
	local events = arenaEvents()
	if not events then
		return nil
	end
	local storm = events.Storm
	if storm == nil and type(events.GetStorm) == "function" then
		local ok, result = pcall(events.GetStorm)
		storm = if ok then result else nil
	end
	if type(storm) ~= "table" or next(storm) == nil or storm.StartsAt == nil then
		return nil
	end
	return storm
end

local function stormModule(): any?
	local module = ReplicatedStorage.Shared:FindFirstChild("Storm")
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function stormPhase(storm, t: number): string
	local phase = guarded(stormModule(), "Storm", "Phase", nil, storm, t)
	if type(phase) == "string" then
		return phase
	end
	if t < storm.StartsAt then
		return "Waiting"
	end
	return if t < storm.ClosedAt then "Closing" else "Closed"
end

local function stormRadius(storm, t: number): number
	local radius = guarded(stormModule(), "Storm", "RadiusAt", nil, storm, t)
	if type(radius) == "number" then
		return radius
	end
	local alpha = math.clamp((t - storm.StartsAt) / math.max(storm.ClosedAt - storm.StartsAt, 1e-3), 0, 1)
	return storm.StartRadius + (storm.EndRadius - storm.StartRadius) * alpha
end

local function stormCentre(storm): Vector3
	local centre = guarded(stormModule(), "Storm", "Centre", nil, storm)
	if typeof(centre) == "Vector3" then
		return centre
	end
	return if typeof(storm.Centre) == "Vector3" then storm.Centre else Config.Arena.Center
end

-- ------------------------------------------------------------------ Trials dungeon navigation

-- A Trials dungeon region (TrialService / DungeonBuilder) carries Nav = { Nodes = {Vector3}, Adjacent = {{index}} }, the
-- layout's walk graph. Out of combat an ally bot follows the nearest party player along it (shortest path between nav
-- nodes, then straight at them once in sight), and it walks to downed allies the same way. Elsewhere (no Nav) none of
-- this runs. One table, so the module's top level stays well under Luau's 200-local limit.
local Nav = {}
Nav.Blocked = setmetatable({}, { __mode = "k" }) :: any -- [nav] = { [edgeKey] = { Blocked, At } }

-- Whether a body walks straight from a to b (a sweep at chest height against walls and closed gates).
function Nav.clear(a: Vector3, b: Vector3): boolean
	local offset = flat(b - a)
	local distance = offset.Magnitude
	if distance < 0.5 then
		return true
	end
	local origin = Vector3.new(a.X, Config.Arena.FloorY + Config.Combat.ProjectileHeight, a.Z)
	return workspace:Spherecast(origin, Config.Combat.CharacterRadius * 0.8, offset.Unit * distance, ArenaQuery.GetCollisionParams()) == nil
end

-- Whether the edge a-b is walled off right now (a closed gate), cached for a moment per graph.
function Nav.edgeBlocked(nav, a: number, b: number): boolean
	local cache = Nav.Blocked[nav]
	if not cache then
		cache = {}
		Nav.Blocked[nav] = cache
	end
	local edgeKey = if a < b then a * 100000 + b else b * 100000 + a
	local entry = cache[edgeKey]
	local t = os.clock()
	if entry and t - entry.At < 1.5 then
		return entry.Blocked
	end
	local p, q = nav.Nodes[a], nav.Nodes[b]
	local blocked = ArenaQuery.IsBlocked(Vector3.new(p.X, Config.Arena.FloorY + 3, p.Z), Vector3.new(q.X, Config.Arena.FloorY + 3, q.Z))
	cache[edgeKey] = { Blocked = blocked, At = t }
	return blocked
end

-- The nav node nearest `position` that it can walk straight to (else simply the nearest).
function Nav.nearestNode(nav, position: Vector3): number?
	local ranked = {}
	for i, node in nav.Nodes do
		table.insert(ranked, { Index = i, Distance = flat(node - position).Magnitude })
	end
	table.sort(ranked, function(x, y)
		return x.Distance < y.Distance
	end)
	for i = 1, math.min(6, #ranked) do
		if Nav.clear(position, nav.Nodes[ranked[i].Index]) then
			return ranked[i].Index
		end
	end
	return if ranked[1] then ranked[1].Index else nil
end

-- Shortest node path from a to b (Dijkstra; the graphs are small). `respectGates`: skip edges walled off now.
function Nav.path(nav, a: number, b: number, respectGates: boolean): { number }?
	local dist, prev, done = { [a] = 0 }, {}, {}
	while true do
		local current, best = nil, INF
		for node, d in dist do
			if not done[node] and d < best then
				current, best = node, d
			end
		end
		if current == nil then
			return nil
		end
		if current == b then
			break
		end
		done[current] = true
		for _, n in nav.Adjacent[current] or EMPTY do
			if not done[n] and not (respectGates and Nav.edgeBlocked(nav, current, n)) then
				local d = best + flat(nav.Nodes[n] - nav.Nodes[current]).Magnitude
				if d < (dist[n] or INF) then
					dist[n] = d
					prev[n] = current
				end
			end
		end
	end
	local path = { b }
	while path[1] ~= a do
		local p = prev[path[1]]
		if p == nil then
			return nil
		end
		table.insert(path, 1, p)
	end
	return path
end

-- The planar direction toward `goal` through the dungeon: straight when nothing is in the way, else along the nav
-- path (re-planned every 1.2 s or when the goal moves), aiming at the furthest of the next waypoints in sight.
function Nav.direction(bot, goal: Vector3): Vector3
	local me = botPosition(bot)
	local offset = flat(goal - me)
	if offset.Magnitude < 0.5 then
		return Vector3.zero
	end
	local nav = bot.Region and bot.Region.Nav
	if nav == nil or #nav.Nodes == 0 or Nav.clear(me, goal) then
		bot.NavPath = nil
		return offset.Unit
	end
	local t = os.clock()
	local cache = bot.NavPath
	if cache == nil or t > cache.Until or flat(cache.Goal - goal).Magnitude > 10 then
		local a = Nav.nearestNode(nav, me)
		local b = Nav.nearestNode(nav, goal)
		local path = if a and b then (Nav.path(nav, a, b, true) or Nav.path(nav, a, b, false)) else nil
		cache = { Path = path or {}, Goal = goal, Until = t + 1.2, Index = 1 }
		bot.NavPath = cache
	end
	local path = cache.Path
	if #path == 0 then
		return offset.Unit
	end
	for i = math.min(#path, cache.Index + 4), cache.Index, -1 do
		local node = nav.Nodes[path[i]]
		if Nav.clear(me, node) then
			cache.Index = i
			if flat(node - me).Magnitude < 3 and i < #path then
				cache.Index = i + 1
				node = nav.Nodes[path[i + 1]]
			end
			return unit(flat(node - me), offset.Unit)
		end
	end
	local node = nav.Nodes[path[math.min(cache.Index, #path)]]
	return unit(flat(node - me), offset.Unit)
end

-- Out of combat: keep up with the nearest party player (nil when there is none standing).
function Nav.follow(bot, ctx): Vector3?
	local Players = game:GetService("Players")
	local me = botPosition(bot)
	local best, bestDistance = nil, INF
	for _, ally in ctx.Allies do
		if Players:GetPlayerFromCharacter(ally.Model) then
			local distance = flat(ally.Position - me).Magnitude
			if distance < bestDistance then
				best, bestDistance = ally, distance
			end
		end
	end
	if best == nil then
		return nil
	end
	if bot.FollowSpread == nil then
		bot.FollowSpread = 6 + randf() * 6
	end
	if bestDistance <= bot.FollowSpread and Nav.clear(me, best.Position) then
		return Vector3.zero
	end
	return Nav.direction(bot, best.Position)
end

-- Where the bot wants to go this Think, as a planar direction (zero to hold still).
local function steer(bot, ctx): Vector3
	local me = botPosition(bot)
	local target = ctx.Target
	local enemies = ctx.Enemies
	local goal = Vector3.zero
	if bot.Region and bot.Region.Nav and #enemies == 0 and bot.Objective == nil then
		-- a Trials dungeon with nothing to fight: follow the party through the halls (not a world soldier: it marches)
		local follow = Nav.follow(bot, ctx)
		if follow ~= nil then
			return follow
		end
	end
	if bot.Lane == "Healer" then
		-- behind the most hurt ally, or else behind the one nearest the enemy (the frontline)
		local anchor = nil
		local lowest = 0.95
		for _, ally in ctx.Allies do
			if ally.Health < lowest then
				lowest = ally.Health
				anchor = ally.Position
			end
		end
		if anchor == nil then
			local front = INF
			for _, ally in ctx.Allies do
				for _, enemy in enemies do
					local gap = flat(ally.Position - enemy.Position).Magnitude
					if gap < front then
						front = gap
						anchor = ally.Position
					end
				end
			end
		end
		if anchor ~= nil then
			local away = if enemies[1] then unit(anchor - enemies[1].Position) else Vector3.zero
			local spot = anchor + away * (if bot.ChampionId == "Lyra" then 6 else 9) -- Lyra: inside her Chorus
			if flat(spot - me).Magnitude > 3 then
				goal = unit(spot - me)
			end
		elseif target ~= nil and target.Distance > preferredRange(bot) then
			goal = unit(target.Position - me)
		elseif target == nil and bot.Objective ~= nil and typeof(bot.Objective.Goal) == "Vector3" then
			-- a world soldier healer with nobody to tend: march on its objective with the rest
			local gap = flat(bot.Objective.Goal - me)
			if gap.Magnitude > (bot.Objective.Hold or 8) then
				goal = unit(gap)
			end
		end
		if enemies[1] and enemies[1].Distance < 11 then
			goal = unit(goal * 0.5 + unit(me - enemies[1].Position) * 1.5)
		end
	elseif target ~= nil then
		local range = preferredRange(bot)
		local toward = unit(target.Position - me)
		if bot.Lane == "Melee" then
			-- hurt and with a healer about: fall back to them for a moment
			if ctx.Health < 0.25 and ctx.Healer ~= nil and target.Health > 0.4 then
				goal = unit(ctx.Healer.Position - me)
			elseif target.Distance > range then
				goal = toward
			end
		else
			if target.Distance > range + 4 then
				goal = toward
			elseif target.Distance < range - 4 then
				goal = -toward
			end
			-- kite melee that close in
			for _, enemy in enemies do
				if enemy.Melee and enemy.Distance < 10 then
					goal = unit(goal + unit(me - enemy.Position) * 2)
					break
				end
			end
		end
		-- strafe round the target while fighting
		if target.Distance < 40 then
			if os.clock() >= bot.StrafeUntil then
				bot.StrafeSign = if randf() < 0.5 then -1 else 1
				bot.StrafeUntil = os.clock() + 0.5 + randf() * 1.1
			end
			local side = Vector3.new(-toward.Z, 0, toward.X) * bot.StrafeSign
			goal = goal + side * bot.Difficulty.Juke * (if bot.Lane == "Melee" then 0.4 else 0.8)
		end
	elseif bot.Objective ~= nil and typeof(bot.Objective.Goal) == "Vector3" then
		-- a world soldier with nobody in sight: march on its objective, then mill about inside its Hold radius
		local hold = bot.Objective.Hold or 8
		local gap = flat(bot.Objective.Goal - me)
		if gap.Magnitude > hold then
			goal = unit(gap)
		elseif os.clock() >= bot.StrafeUntil then
			bot.StrafeSign = if randf() < 0.5 then -1 else 1
			bot.StrafeUntil = os.clock() + 1 + randf() * 2
		else
			goal = Vector3.new(-gap.Z, 0, gap.X).Unit * 0.35 * bot.StrafeSign
			if goal ~= goal then
				goal = Vector3.zero
			end
		end
	else
		-- nobody in sight: drift toward the middle of the arena (not in a Trials dungeon: its middle is a wall)
		local centre = if bot.Region then bot.Region.Center or Vector3.zero else Config.Arena.Center
		if flat(centre - me).Magnitude > 10 and not (bot.Region and bot.Region.Nav) then
			goal = unit(centre - me)
		end
	end
	if BotService.LosChecksEnabled then
		goal = seekSight(bot, ctx, goal)
	end
	if BotService.CohesionEnabled then
		goal = cohere(bot, ctx, goal)
	end
	if bot.ChampionId == "Tamamo" then
		goal = tamamoGatesGoal(bot, goal)
	end
	-- keep inside the storm's safe circle (where it will be in a moment)
	local storm = currentStorm()
	-- the round storm is the arena's: a bot fighting elsewhere (a Trials room) ignores it
	if storm and (bot.Region == nil or bot.Region == Config.Arena) and stormPhase(storm, serverNow() + 6) ~= "Waiting" then
		local radius = stormRadius(storm, serverNow() + 1.5)
		local fromCentre = flat(me - stormCentre(storm))
		if fromCentre.Magnitude > radius then
			goal = unit(-fromCentre) -- outside: straight back in
		elseif fromCentre.Magnitude > radius - 3 then
			goal = unit(goal * 0.3 - unit(fromCentre) * 2)
		end
	end
	goal = flat(goal)
	return if goal.Magnitude > 0.05 then goal.Unit else Vector3.zero
end

-- Side-steps out of the lane of a hostile skillshot winding up at the bot (BotIntel.Lanes: the lane runs from
-- the caster along its live facing; players read the wind-up from its cast indicator), once it has been up for
-- the bot's Reaction time. Each lane is rolled once against Difficulty.LaneDodge (0 on Easy: those bots only
-- dodge the shot itself).
local function laneDodge(bot, me: Vector3, now: number): Vector3?
	local chance = bot.Difficulty.LaneDodge or 0
	if chance <= 0 then
		return nil
	end
	for _, lane in BotIntel.Lanes() do
		local caster = lane.Caster
		if lane.TeamId == bot.Team or caster == bot.Model or now - lane.StartedAt < bot.Difficulty.Reaction then
			continue
		end
		local dir = facingOf(caster)
		local offset = flat(me - positionOf(caster))
		local along = offset:Dot(dir)
		if along < 0 or along > lane.Length + 1 then
			continue
		end
		local across = Vector3.new(-dir.Z, 0, dir.X)
		local side = offset:Dot(across)
		if math.abs(side) > lane.HalfWidth + hitbox() + 0.4 then
			continue
		end
		local key = `L{lane.Id}`
		if bot.Rolled[key] == nil then
			bot.Rolled[key] = randf() < chance
			if bot.Rolled[key] then
				bot.LaneDodges += 1
			end
		end
		if bot.Rolled[key] then
			local away = if side > 0.05 then 1 elseif side < -0.05 then -1 else bot.StrafeSign
			bot.DodgeDirection = across * away
			bot.DodgeUntil = now + 0.22
			return bot.DodgeDirection
		end
	end
	return nil
end

-- Steps out of an incoming projectile or a warned area the bot noticed (each one rolled once).
local function dodge(bot): Vector3?
	local me = botPosition(bot)
	local now = os.clock()
	if bot.DodgeUntil > now then
		return bot.DodgeDirection
	end
	local shot, shotTime = incoming(bot, 0.7)
	if shot ~= nil and shotTime > 0.08 then
		local key = `P{shot.Id}`
		if bot.Rolled[key] == nil then
			bot.Rolled[key] = randf() < bot.Difficulty.Dodge
		end
		if bot.Rolled[key] then
			local direction = flat(shot.Direction)
			local across = Vector3.new(-direction.Z, 0, direction.X)
			local side = flat(me - shot.Position):Dot(across)
			bot.DodgeDirection = if side >= 0 then across else -across
			bot.DodgeUntil = now + 0.3
			return bot.DodgeDirection
		end
	end
	local laneStep = laneDodge(bot, me, now)
	if laneStep ~= nil then
		return laneStep
	end
	for _, danger in BotIntel.Dangers() do
		if danger.TeamId ~= bot.Team then
			local offset = flat(me - danger.Position)
			if offset.Magnitude < danger.Radius + hitbox() + 0.5 then
				local key = `D{danger.Id}`
				if bot.Rolled[key] == nil then
					-- areas are drawn on the floor: easier to see than a fast shot
					bot.Rolled[key] = randf() < math.min(bot.Difficulty.Dodge + 0.3, 1)
				end
				if bot.Rolled[key] then
					bot.DodgeDirection = unit(offset, bot.Facing)
					bot.DodgeUntil = now + 0.15
					return bot.DodgeDirection
				end
			end
		end
	end
	return nil
end

-- Turns a wanted direction aside from walls and back inside the arena.
local function avoid(bot, direction: Vector3): Vector3
	if direction.Magnitude < 0.05 then
		return direction
	end
	local me = botPosition(bot)
	local region = bot.Region or Config.Arena
	-- a sweep as wide as a body (a thin ray slips past corners the body then catches on)
	local function clear(d: Vector3): boolean
		local reached = ArenaQuery.ResolveSweep(me, d, 5, Config.Combat.CharacterRadius + 0.3)
		return flat(reached - me).Magnitude >= 4.5 and Geometry.IsInsideArena(me + d * 5, region)
	end
	direction = unit(direction)
	if clear(direction) then
		return direction
	end
	for _, turn in { 40, -40, 80, -80, 125, -125 } do
		local d = rotateY(direction, turn * bot.StrafeSign)
		if clear(d) then
			return d
		end
	end
	if region.Nav then
		return direction -- a dungeon: its centre may be behind a wall; keep sliding along this one
	end
	return unit((region.Center or Vector3.zero) - me)
end

-- Trials: a teammate who is down (attribute Downed, set by TrialService) is brought back by an ally standing within
-- Config.Trials.ReviveRadius of them for ReviveTime (TrialService counts a bot standing there as reviving). When it is
-- reasonably safe the bot walks over and stays by the body, still fighting from there (it keeps its target, casts and
-- dodges); with a crowd or a boss on the body, or the bot itself low, it keeps fighting and tries again later.
-- Returns the steering goal while reviving, else nil. Outside Trials nobody is ever Downed, so this is a no-op.
-- Goal circles (BotIntel.MarkGoal: a raid's soak circles) are filled by the bots nearest to them: a bot walks in
-- when it is one of the (Need - bodies already inside that are not bots) nearest living bots of its team within
-- SOAK_SEARCH, then holds still near the middle. Returns the steering goal, else nil.
local SOAK_SEARCH = 120
local function soakGoal(bot): Vector3?
	local goalList = BotIntel.Goals()
	if #goalList == 0 then
		return nil
	end
	local me = botPosition(bot)
	for _, goal in goalList do
		if goal.TeamId ~= "" and goal.TeamId ~= bot.Team then
			continue
		end
		local mine = flat(me - goal.Position).Magnitude
		if mine > SOAK_SEARCH then
			continue
		end
		-- non-bot bodies (players) already standing in it count first
		local need = goal.Need
		for other, record in CombatService.GetCombatants() do
			if record.Alive and record.TeamId == bot.Team and not bots[other]
				and flat(record.Root.Position - goal.Position).Magnitude <= goal.Radius
			then
				need -= 1
			end
		end
		if need <= 0 then
			continue
		end
		-- my rank among the living bots of my team by distance to the circle
		local rank = 1
		for other, otherBot in bots do
			if other ~= bot.Model and otherBot.Team == bot.Team and other.Parent and CombatService.IsAlive(other) then
				local d = flat(botPosition(otherBot) - goal.Position).Magnitude
				if d < mine or (d == mine and other.Name < bot.Model.Name) then
					rank += 1
				end
			end
		end
		if rank <= need then
			local offset = flat(goal.Position - me)
			if offset.Magnitude > goal.Radius * 0.45 then
				return if bot.Region and bot.Region.Nav then Nav.direction(bot, goal.Position) else unit(offset)
			end
			return Vector3.zero
		end
	end
	return nil
end

local REVIVE_SEARCH = 70 -- studs: how far a downed ally may be
local REVIVE_THREAT_RADIUS = 10 -- enemies this close to the body count as danger
local function threatNear(enemies, point: Vector3, radius: number): number
	local threat = 0
	for _, enemy in enemies do
		if flat(enemy.Position - point).Magnitude <= radius then
			local model = enemy.Model
			threat += if model:GetAttribute("Boss") == true then 3 elseif model:GetAttribute("Elite") ~= nil then 2 else 1
		end
	end
	return threat
end

local function reviveGoal(bot, ctx): Vector3?
	local trials = Config.Trials
	if not trials or bot.Region == nil or bot.Region == Config.Arena then
		bot.ReviveTarget = nil
		return nil
	end
	local me = botPosition(bot)
	local dungeon = bot.Region.Nav ~= nil -- a Trials dungeon: the body may be rooms away, reached along the nav graph
	local best, bestPosition, bestDistance = nil, nil, if dungeon then 600 else REVIVE_SEARCH
	for other, record in CombatService.GetCombatants() do
		if other ~= bot.Model and other.Parent and record.TeamId == bot.Team and other:GetAttribute("Downed") == true
			and not record.Alive and insideRegion(record.Root.Position, bot.Region, 6)
		then
			local distance = flat(record.Root.Position - me).Magnitude
			-- keep going to the one it already chose unless another is much nearer
			if other == bot.ReviveTarget then
				distance -= 8
			end
			if distance < bestDistance then
				best, bestPosition, bestDistance = other, record.Root.Position, distance
			end
		end
	end
	if best == nil or bestPosition == nil then
		bot.ReviveTarget = nil
		return nil
	end
	local committed = best == bot.ReviveTarget
	local threat = threatNear(ctx.Enemies, bestPosition, REVIVE_THREAT_RADIUS)
	local close = threatNear(ctx.Enemies, me, 6)
	-- hysteresis: once on the way, it takes a bit more to scare it off
	local limit = if committed then 4 else 3
	local safe = threat < limit and close < limit + 1 and (ctx.Health >= 0.3 or threat == 0)
	-- a telegraphed strike about to land on the body (BotIntel): wait it out
	if safe then
		for _, danger in BotIntel.Dangers() do
			if danger.TeamId ~= bot.Team and flat(danger.Position - bestPosition).Magnitude <= danger.Radius + 1.5 then
				safe = false
				break
			end
		end
	end
	if not safe then
		bot.ReviveTarget = nil
		return nil
	end
	bot.ReviveTarget = best
	bot.Revives = (bot.Revives or 0) + (if committed then 0 else 1)
	local offset = flat(bestPosition - me)
	local radius = (trials.ReviveRadius or 6) * 0.55
	if offset.Magnitude > radius then
		return if dungeon then Nav.direction(bot, bestPosition) else unit(offset)
	end
	-- there: hold still by the body (a little sidestep keeps a melee bot from being a sitting duck)
	local target = ctx.Target
	if target ~= nil and target.Distance < 8 and bot.Lane ~= "Melee" then
		local away = unit(me - target.Position)
		local spot = bestPosition + away * radius * 0.8
		if flat(spot - me).Magnitude > 0.8 then
			return unit(spot - me) * 0.6
		end
	end
	return Vector3.zero
end

local function think(bot)
	local enemies, allies, orb = perceive(bot)
	local ctx = {
		Enemies = enemies,
		Allies = allies,
		Health = healthOf(bot.Model),
		Target = nil,
		Healer = nil,
		Orb = orb,
		Anchor = nil,
	}
	for _, ally in allies do
		if ally.Lane == "Healer" then
			ctx.Healer = ally
		end
	end
	if BotService.CohesionEnabled then
		ctx.Anchor = anchorOf(bot, ctx)
		updateRogue(bot, ctx)
	end
	local target = chooseTarget(bot, enemies, orb, ctx)
	ctx.Target = target
	bot.Target = if target then target.Model else nil
	decide(bot, ctx)
	bot.Wanted = steer(bot, ctx)
	local revive = reviveGoal(bot, ctx)
	if revive ~= nil then
		bot.Wanted = revive
	end
	local soak = soakGoal(bot)
	if soak ~= nil then
		bot.Wanted = soak
	end
	if target ~= nil and bot.Casting == nil and not has(bot.Model, "Dashing") then
		face(bot, target.Position)
	end
end

-- Test instrumentation: time spent walking into geometry without getting anywhere.
local function trackStuck(bot, dt: number)
	local model = bot.Model
	local wanted = bot.MoveVelocity.Magnitude
	local root = bot.Root
	local free = not has(model, "Dashing") and root:FindFirstChild("KnockbackVelocity") == nil
	if free and wanted > 2 and flat(root.AssemblyLinearVelocity).Magnitude < wanted * 0.25 then
		bot.StuckTime += dt
		bot.StuckTotal += dt
		bot.MaxStuck = math.max(bot.MaxStuck, bot.StuckTime)
	else
		bot.StuckTime = 0
	end
end

-- Drives the body: the Humanoid walks planar `velocity` (its WalkSpeed set to that speed, so it is exactly the
-- MoveSpeed CharacterStateService allows, or Skadi's ice slide).
local function walk(bot, velocity: Vector3)
	local humanoid = bot.Humanoid
	local v = flat(velocity)
	bot.MoveVelocity = v
	if v.Magnitude > 0.01 then
		humanoid.WalkSpeed = v.Magnitude
		humanoid:Move(v.Unit, false)
	else
		humanoid:Move(Vector3.zero, false)
	end
end

local function step(bot, dt: number)
	local model = bot.Model
	if not CombatService.IsAlive(model) then
		walk(bot, Vector3.zero)
		return
	end
	local now = os.clock()
	-- late aim: release the cast in progress as it ends, re-aimed then (a dash then runs on the server)
	local casting = bot.Casting
	if casting ~= nil and now >= casting.ReleaseAt then
		bot.Casting = nil
		local aim = casting.Reaim()
		local released = true
		if BotService.LosChecksEnabled and not shotClear(bot, casting.Definition, aim) then
			-- the target slipped behind cover during the wind-up: cancel it (cooldown refunded), as a player would
			cancelCast(bot, casting.Slot, casting.Definition)
			released = has(model, "Casting") -- not cancellable: it goes anyway
		end
		if released then
			face(bot, aim)
			countShot(bot, casting.Definition, aim)
			if AbilityService.BotRelease(model, casting.Slot, aim) then
				noteRecast(bot, casting.Slot, casting.Definition)
			end
		end
	elseif casting ~= nil and alive(bot.Target) then
		-- keep turning with the target through the wind-up (a channel's shots follow the facing)
		face(bot, positionOf(bot.Target))
	end
	if now >= bot.NextThink then
		bot.NextThink = now + bot.Difficulty.Think * (0.8 + 0.4 * randf())
		think(bot)
	end
	if bot.RayTarget ~= nil then
		keepRay(bot)
	end
	if bot.BeatPress ~= nil and serverNow() >= bot.BeatPress.At then
		beatRelease(bot)
	end
	local direction = dodge(bot)
	if direction == nil then
		direction = bot.Wanted
	end
	direction = avoid(bot, direction)
	local speed = math.max(model:GetAttribute("MoveSpeed") or 0, 0)
	-- a dash's startup and recovery hold the body still (the server drives the dash itself); Rolling Sun's
	-- ball is driven by KhepriService
	if has(model, "Dashing") or has(model, "Rolling") then
		speed = 0
	end
	local velocity = direction * speed
	-- Skadi's ice: an enemy standing on it slides (SkadiLogic.GroundVelocity, as a player's MovementController)
	local slid = logicCall("Skadi", "GroundVelocity", nil, model, velocity, dt)
	if typeof(slid) == "Vector3" then
		velocity = slid
	end
	walk(bot, velocity)
	trackStuck(bot, dt)
	-- forget old dodge rolls now and then
	if now >= bot.ForgetAt then
		bot.ForgetAt = now + 3
		table.clear(bot.Rolled)
	end
end

-- ------------------------------------------------------------------ lifecycle

-- A champion for `lane`, avoiding `taken` (champion ids already on the bot's team: a set {[id] = true} or a
-- list) when it can.
function BotService.PickChampion(lane: string, taken: { [any]: any }?): string
	local pool = Config.Bots.Lanes[lane] or Config.Bots.Lanes.Melee
	local function isTaken(id: string): boolean
		return taken ~= nil and (taken[id] ~= nil or table.find(taken :: any, id) ~= nil)
	end
	local free = {}
	for _, id in pool do
		if not isTaken(id) then
			table.insert(free, id)
		end
	end
	local from = if #free > 0 then free else pool
	return from[rng:NextInteger(1, #from)]
end

local function getFolder(): Folder
	local folder = workspace:FindFirstChild("MatchBots")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "MatchBots"
		folder.Parent = workspace
	end
	return folder :: Folder
end

-- Spawns a bot playing `championId` for `teamId` at `position` facing `facing` (planar), at `difficulty`
-- (Config.Bots.Difficulties key; unknown falls back to DefaultDifficulty). Returns its Model: a figure in the
-- champion's look (SummonService body) in Workspace.MatchBots, registered with CombatService (wounds on),
-- attribute IsBot = true. Despawning it (BotService.Despawn, or Remove then SummonService.Despawn) ends the
-- bot. The caller applies any freeze (Preparing / Invulnerable) as for players.
function BotService.Spawn(botName: string, teamId: string, championId: string, difficulty: string?, position: Vector3, facing: Vector3?): Model
	local definition = ChampionDefinitions[championId]
	assert(definition and definition.Playable ~= false, `unknown champion {championId}`)
	local model = SummonService.Spawn({
		Name = botName,
		TeamId = teamId,
		ChampionId = championId,
		Position = position,
		Facing = facing,
		Wounds = true, -- every player and AI fighter takes wounds
		Figure = true,
	})
	model.Parent = getFolder()
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	-- faces like a player: an AimAlign the bot turns (it strafes and backs off while facing its target)
	humanoid.AutoRotate = false
	local attachment = Instance.new("Attachment")
	attachment.Name = "AimAttachment"
	attachment.Parent = root
	local align = Instance.new("AlignOrientation")
	align.Name = "AimAlign"
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.RigidityEnabled = false
	align.Responsiveness = Config.Aim.TurnResponsiveness
	align.MaxTorque = math.huge
	align.CFrame = root.CFrame.Rotation
	align.Parent = root
	CooldownService.ResetAll(model, nil)
	model:SetAttribute("IsBot", true)

	local difficultyName = if difficulty and Config.Bots.Difficulties[difficulty] then difficulty else Config.Bots.DefaultDifficulty
	local region = Config.Arena
	local found = false
	for _, candidate in REGIONS do
		if insideRegion(position, candidate, 0) then
			region = candidate
			found = true
			break
		end
	end
	if not found then
		for _, candidate in BotService.ExtraRegions do
			if insideRegion(position, candidate, 0) then
				region = candidate
				break
			end
		end
	end
	local now = os.clock()
	local bot = {
		Model = model,
		Humanoid = humanoid,
		Root = root,
		Align = align,
		Team = teamId,
		ChampionId = championId,
		Champion = definition,
		Lane = definition.Lane or "Melee",
		Playbook = PLAYBOOKS[championId] or PLAYBOOKS.Bront,
		Difficulty = Config.Bots.Difficulties[difficultyName],
		DifficultyName = difficultyName,
		Region = region,
		Facing = unit(facing or FORWARD),
		NextThink = now + 0.3 + randf() * 0.3,
		StrafeSign = 1,
		StrafeUntil = 0,
		DodgeUntil = 0,
		DodgeDirection = Vector3.zero,
		Rolled = {},
		ForgetAt = now + 3,
		Wanted = Vector3.zero,
		MoveVelocity = Vector3.zero,
		Rejects = {},
		Uses = {},
		Casting = nil, -- { Slot, ReleaseAt, Definition, Reaim }
		Target = nil :: Model?,
		GambleAt = 0,
		BurrowedAt = 0,
		-- going rogue (cohesion): until when, when it may roll again / go again, which side it flanks, the dive target
		RogueUntil = 0,
		NextRogueRoll = 0,
		RogueReadyAt = 0,
		RogueSide = 1,
		RogueTarget = nil :: Model?,
		Rogues = 0,
		OrbPresses = 0,
		-- test instrumentation: time pushing into geometry without moving
		StuckTime = 0,
		MaxStuck = 0,
		StuckTotal = 0,
		-- line of sight: the side it strafes to while its target is walled off, until when; test instrumentation:
		-- projectile shots fired, and those fired with geometry between the bot and the aimed point
		LosSide = 0,
		LosUntil = 0,
		Shots = 0,
		BlindShots = 0,
		-- Ostra: who her Ray of Dawn pours into, renewed every step between thinks (keepRay)
		RayTarget = nil :: Model?,
		-- Ariadne: when she last planted a spindle
		SpindleAt = 0,
		-- Lyra: a press held for her next beat { Slot, Aim, Reaim, Pick, At (server time) }; test instrumentation
		BeatPress = nil,
		BeatWaits = 0,
		-- Tamamo's Mirror Fox: whether this bot was fooled by each enemy clone (rolled once per clone)
		Fooled = {} :: { [Model]: boolean },
		FooledCount = 0,
		-- test instrumentation: hostile skillshot wind-ups side-stepped (rolled to dodge)
		LaneDodges = 0,
		-- Recast windows this bot opened (orenRecast), by slot: { Origin, Until (os.clock) }
		Recasts = {},
	}
	bots[model] = bot
	BotService.Start()
	return model
end

-- Moves a bot to another playable region (a Trials room transition: the caller moves the body).
function BotService.SetRegion(model: Model?, region: any)
	local bot = model and bots[model]
	if bot and type(region) == "table" then
		bot.Region = region
	end
end

-- Gives a bot an open-world objective (Pantheon Online's Faction War, Online/WarService), or clears it with nil:
-- { Goal: Vector3? (where to go when nobody is in sight), Hold: number? (studs; mills about within it, default 8),
-- Sight: number? (studs: enemies further away are ignored), Ignore: ((Model) -> boolean)? (enemies it skips) }. With an objective, the bot also treats combatants of its
-- own team as enemies when CombatService.IsHostileOverride says so (both banners' soldiers share team "World").
function BotService.SetObjective(model: Model?, objective: any)
	local bot = model and bots[model]
	if bot then
		bot.Objective = if type(objective) == "table" then objective else nil
	end
end

-- The helper match flow calls: same as Spawn.
BotService.SpawnBot = BotService.Spawn

-- Stops driving a bot (before it is despawned).
function BotService.Remove(model: Model?)
	if model == nil then
		return
	end
	local bot = bots[model]
	bots[model] = nil
	if bot and bot.Humanoid.Parent then
		bot.Humanoid:Move(Vector3.zero, false)
	end
	AbilityService.ForgetBot(model)
end

-- Stops driving a bot and removes its body (the Godot server.despawn for a bot).
function BotService.Despawn(model: Model?)
	if model == nil then
		return
	end
	BotService.Remove(model)
	SummonService.Despawn(model)
end

function BotService.IsBot(model: Model?): boolean
	return model ~= nil and bots[model] ~= nil
end

-- What a bot is doing (debug / tests): its champion, lane, target, health, casts and rejections.
function BotService.Describe(model: Model?): { [string]: any }
	local bot = model and bots[model]
	if bot == nil then
		return {}
	end
	local m = model :: Model
	return {
		Name = m.Name,
		Team = bot.Team,
		Champion = bot.ChampionId,
		Lane = bot.Lane,
		Difficulty = bot.DifficultyName,
		Target = if valid(bot.Target) then bot.Target.Name else "",
		Health = healthOf(m),
		Casting = if bot.Casting then bot.Casting.Slot else "",
		Wanted = bot.Wanted,
		Position = botPosition(bot),
		Uses = table.clone(bot.Uses),
		Rejects = table.clone(bot.Rejects),
		MaxStuck = bot.MaxStuck,
		StuckTotal = bot.StuckTotal,
		Alive = CombatService.IsAlive(m),
		Rogues = bot.Rogues,
		Rogue = bot.RogueUntil > os.clock(),
		OrbHits = bot.OrbPresses,
		Shots = bot.Shots,
		BlindShots = bot.BlindShots,
		WallStops = (ProjectileService.WallStops or {})[m] or 0,
		LaneDodges = bot.LaneDodges,
		BeatWaits = bot.BeatWaits,
		-- Trials: the downed ally it is reviving (or ""), and how many revives it has gone for
		Reviving = if bot.ReviveTarget and bot.ReviveTarget.Parent then bot.ReviveTarget.Name else "",
		Revives = bot.Revives or 0,
	}
end

function BotService.BotList(): { Model }
	local list = {}
	for model in bots do
		table.insert(list, model)
	end
	return list
end

-- One frame for every bot (from RunService.Heartbeat).
function BotService.Tick(dt: number)
	for model, bot in bots do
		if not model.Parent or not CombatService.Get(model) then
			bots[model] = nil
			AbilityService.ForgetBot(model)
			continue
		end
		local ok, err = pcall(step, bot, dt)
		if not ok then
			warnOnce("step" .. bot.ChampionId .. tostring(err), `BotService: {bot.ChampionId} bot step errored: {err}`)
		end
	end
end

-- Connects the per-frame tick (idempotent; Spawn calls it, so the match never has to).
function BotService.Start()
	if heartbeat then
		return
	end
	heartbeat = RunService.Heartbeat:Connect(BotService.Tick)
end

return BotService
