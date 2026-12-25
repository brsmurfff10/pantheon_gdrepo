-- Pantheon Online dungeon gates (roblox/ONLINE.md "Overhaul: the Godforged", Content: Dungeons; builder E2): a zone's
-- dungeon gate opens an **Online dungeon run**, a Trials dungeon (Services/Trials/TrialService, TRIALS.md) played with
-- the hero's Vessel, loadout, gear and level, with XP and item loot, back to the gate at the end.
--
-- Gates: WorldService builds each gate's doorway as a Markers part with attributes DungeonGate (= the Trials realm id,
-- Shared/Trials/Realms) and GateId (+ ZoneId) in Workspace.World.<ZoneId>.Markers; this service rescans for them.
-- A player in the world who walks into a doorway (or presses F near it: action OpenGate) gets OnlineEvent
-- "DungeonPrompt"; ENTER sends EnterDungeon(gateId).
--
-- Party: the player plus members of their in-game party (attribute PartyId, PartyService; else their Roblox party) in the world, alive and within Config.Online.DungeonPartyRadius (40) studs
-- of the gate, nearest first, up to Config.Trials.MaxPartySize (4). Solo is fine.
--
-- The run: TrialService.StartOnlineRun(players, realmId, opts) (see TrialService's header). Here:
--   level        the party's mean hero level (rounded); mobs get Leveling.MobPower(level) (= Power x MobPowerScale) and
--                MobLevel = level (item level, XP)
--   bodies       the hero's champion (ProfileService.Active(player).ChampionId); LoadoutService.Apply(player, character)
--                after every spawn; GearStatService applies gear + level power while the player attribute InOnlineRun
--                is set (TrialService sets it for the run)
--   entering     players stay in the world (invulnerable) while the dungeon builds, then WorldService.LeaveWorld(player,
--                false) right before their run body spawns
--   kills        every player still in the run gets the mob's XP (Leveling.MobXp, as in the world: the whole party, no
--                tagging); items and gold piles come from LootService (mobs with the attribute OnlineRun)
--   realm boss   on top of LootService's boss drops, each player gets a guaranteed Legendary-or-better roll and an Echo
--                (LootService.DropEcho / LoadoutService.GrantEcho, whichever exists: A1's hook)
--   boons        offered as in Trials; they are the run's only (BoonService.Clear at the end)
--   end          victory or wipe: RunEnd carries Online = true and, per userId (string keys), Loot = {Item} (the items
--                that dropped for them), Gold (obols x Config.Online.DungeonObolGold x Power(level), plus gold piles) and
--                Xp. Obols become gold (InventoryService.AddGold) at the end, or when a player leaves early. On leaving
--                the run (LeaveRun, the end screen's RETURN, or EndDelay) unclaimed ground loot goes to the bag
--                (LootService.CollectAll) and the player is put back in the world at the gate
--                (WorldService.ReturnToWorld); the lobby only if that fails.
--   quests       Signal DungeonCleared(player, realmId) for every player still in the run at a victory (QuestService).
--   warden       when the realm boss rises (Workspace.Trials.Mobs), BossIntroService plays its entrance (wave 9)
--   analytics    the Dungeon funnel (Telemetry): 1 Queued (gate) · 2 Entered · 3 Warden · 4 Cleared, Progression
--                "DungeonClear"; not for the raid (Scripted runs: RaidService logs its own)
--
-- OnlineEvent kinds (server -> client):
--   "DungeonPrompt"   { GateId, ZoneId, Name, Realm, RealmId, RecommendedLevel, Level, PartyMembers = {{ UserId, Name,
--                     ChampionId, Level }} }   (Level = the monster level the party would get)
--   "DungeonEntering" { GateId, Name, Realm }   (the run is being built; to every party member)
-- OnlineAction (client -> server):
--   ("OpenGate", gateId)       re-open the prompt standing near the gate (F), within DungeonUseRange (30)
--   ("EnterDungeon", gateId)   start the run, within DungeonEnterRange (45) of the gate
--
-- Config.Online keys read (all optional): DungeonPartyRadius 40, DungeonUseRange 30, DungeonEnterRange 45,
-- DungeonObolGold 0.5, DungeonPromptCooldown 3, DungeonEntryProtection 20.
--
-- API: DungeonGateService.Start(), DungeonGateService.DungeonCleared (Signal), DungeonGateService.IsInDungeon(player),
--      DungeonGateService.Gates() -> { {GateId, ZoneId, RealmId, Position} },
--      DungeonGateService.StartGroupRun(players, realmId, extra?) (the Dungeon Finder's matched groups, with companions).
-- Debug (TrainingService.RegisterDebugCommand): DungeonEnter(player?, gateId?) starts a run from the player's zone gate
--      wherever they stand (Studio).
--
-- Every other module is optional: lazily required, pcall'd, warned about once.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)

local Services = script.Parent.Parent

local DungeonGateService = {}
DungeonGateService.DungeonCleared = Signal.new() -- (player, realmId)

----------------------------------------------------------------------------------------------------
-- Settings and lazy modules
----------------------------------------------------------------------------------------------------

local function setting(name: string, default: number): number
	local online = (Config :: any).Online
	local value = if type(online) == "table" then online[name] else nil
	return if type(value) == "number" then value else default
end

local PARTY_RADIUS = setting("DungeonPartyRadius", 40)
local USE_RANGE = setting("DungeonUseRange", 30)
local ENTER_RANGE = setting("DungeonEnterRange", 45)
local OBOL_GOLD = setting("DungeonObolGold", 0.5)
local PROMPT_COOLDOWN = setting("DungeonPromptCooldown", 3)
local ENTRY_PROTECTION = setting("DungeonEntryProtection", 20)
local MAX_PARTY = (Config.Trials and Config.Trials.MaxPartySize) or 4
local MAX_LOOT_SHOWN = 16 -- items per player on the results screen

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(`[DungeonGateService] {message}`)
	end
end

-- Lazy, pcall'd require of a module by path from `root` ("Online/WorldService"); nil (warned once) when missing.
local function lazy(root: Instance, path: string): () -> any
	local cached: any = nil
	return function()
		if cached ~= nil then
			return cached or nil
		end
		local ok, result = pcall(function()
			local node: Instance = root
			for part in string.gmatch(path, "[^/]+") do
				node = node:FindFirstChild(part) or error(`{path} not found`)
			end
			return require(node :: ModuleScript)
		end)
		if ok and type(result) == "table" then
			cached = result
		else
			-- a missing module may still arrive (parallel builders); only a broken one is given up on
			if ok or not string.find(tostring(result), "not found", 1, true) then
				cached = false
			end
			warnOnce("lazy:" .. path, `optional module {path} unavailable: {result}`)
		end
		return cached or nil
	end
end

local getNet = lazy(Services, "Online/OnlineNet")
local getProfile = lazy(Services, "Online/ProfileService")
local getWorld = lazy(Services, "Online/WorldService")
local getLoot = lazy(Services, "Online/LootService")
local getItems = lazy(Services, "Online/ItemService")
local getInventory = lazy(Services, "Online/InventoryService")
local getProgression = lazy(Services, "Online/ProgressionService")
local getGear = lazy(Services, "Online/GearStatService")
local getLoadout = lazy(Services, "Online/LoadoutService")
local getTrials = lazy(Services, "Trials/TrialService")
local getMobs = lazy(Services, "Trials/MobService")
local getCombat = lazy(Services, "CombatService")
local getStates = lazy(Services, "CharacterStateService")
local getTraining = lazy(Services, "TrainingService")
local getLeveling = lazy(ReplicatedStorage, "Shared/Online/Leveling")
local getRealms = lazy(ReplicatedStorage, "Shared/Trials/Realms")
-- wave 9 (stream D): the warden's entrance and the Dungeon funnel
local getIntro = lazy(Services, "Online/BossIntroService")
local getTelemetry = lazy(Services, "Online/Telemetry")
-- wave 9 (integration): fastest-clear boards
local getBoards = lazy(Services, "Online/LeaderboardService")

local function call(module: any, name: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil
	end
	local ok, result = pcall(module[name], ...)
	if not ok then
		warnOnce("call:" .. name .. tostring(result), `{name} failed: {result}`)
	end
	return ok, result
end

local function fire(player: Player, kind: string, data: any)
	call(getNet(), "Fire", player, kind, data)
end

local function toast(player: Player, text: string, kind: string?)
	fire(player, "Toast", { Text = text, Kind = kind or "Info" })
end

----------------------------------------------------------------------------------------------------
-- Small helpers
----------------------------------------------------------------------------------------------------

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function alive(player: Player): boolean
	local character = player.Character
	if not character then
		return false
	end
	local combat = getCombat()
	if combat and type(combat.IsAlive) == "function" then
		local ok, result = pcall(combat.IsAlive, character)
		return ok and result == true
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

local function hero(player: Player): any?
	local ok, character = call(getProfile(), "Active", player)
	return if ok and type(character) == "table" then character else nil
end

local function heroLevel(player: Player): number
	local h = hero(player)
	if h and type(h.Level) == "number" then
		return h.Level
	end
	local attr = player:GetAttribute("OnlineLevel")
	return if type(attr) == "number" then attr else 1
end

local function heroChampion(player: Player): string?
	local h = hero(player)
	if h and type(h.ChampionId) == "string" then
		return h.ChampionId
	end
	local attr = player:GetAttribute("ChampionId")
	return if type(attr) == "string" then attr else nil
end

local function power(level: number): number
	local lev = getLeveling()
	if lev and type(lev.Power) == "function" then
		local ok, result = pcall(lev.Power, level)
		if ok and type(result) == "number" then
			return result
		end
	end
	return 1 + 0.07 * (math.max(level, 1) - 1)
end

local function mobPower(level: number): number
	local lev = getLeveling()
	if lev and type(lev.MobPower) == "function" then
		local ok, result = pcall(lev.MobPower, level)
		if ok and type(result) == "number" then
			return result
		end
	end
	return power(level) * setting("MobPowerScale", 1)
end

local function realmName(realmId: string): string
	local realms = getRealms()
	local realm = realms and realms.Realms and realms.Realms[realmId]
	return if realm and type(realm.Name) == "string" then realm.Name else realmId
end

local function protect(player: Player, duration: number)
	local character = player.Character
	local states = getStates()
	if character and states and type(states.Apply) == "function" and alive(player) then
		pcall(states.Apply, character, "Invulnerable", duration)
	end
end

local function unprotect(player: Player)
	local character = player.Character
	local states = getStates()
	if character and states and type(states.Remove) == "function" then
		pcall(states.Remove, character, "Invulnerable")
	end
end

----------------------------------------------------------------------------------------------------
-- Gates (WorldService's Markers parts with the DungeonGate attribute)
----------------------------------------------------------------------------------------------------

type Gate = { Key: string, GateId: string, RealmId: string, ZoneId: string, Part: BasePart }

local gates: { [string]: Gate } = {}

local function scanGates()
	for key, gate in gates do
		if not gate.Part.Parent then
			gates[key] = nil
		end
	end
	local root = workspace:FindFirstChild("World")
	if not root then
		return
	end
	for _, zoneFolder in root:GetChildren() do
		local markers = zoneFolder:FindFirstChild("Markers")
		if not markers then
			continue
		end
		for _, part in markers:GetChildren() do
			local realmId = part:GetAttribute("DungeonGate")
			if part:IsA("BasePart") and type(realmId) == "string" then
				local gateId = part:GetAttribute("GateId")
				local zoneId = part:GetAttribute("ZoneId") or zoneFolder:GetAttribute("ZoneId") or zoneFolder.Name
				gateId = if type(gateId) == "string" then gateId else realmId .. "Gate"
				local key = tostring(zoneId) .. "/" .. gateId
				if not gates[key] or gates[key].Part ~= part then
					gates[key] = { Key = key, GateId = gateId, RealmId = realmId, ZoneId = tostring(zoneId), Part = part }
				end
			end
		end
	end
end

-- Whether `position` stands in the gate's doorway (its marker box, planar, with a little slack).
local function inDoorway(gate: Gate, position: Vector3): boolean
	local part = gate.Part
	local rel = part.CFrame:PointToObjectSpace(position)
	return math.abs(rel.X) <= part.Size.X / 2 + 1 and math.abs(rel.Z) <= part.Size.Z / 2 + 1.5
end

local function gateDistance(gate: Gate, position: Vector3): number
	return flat(gate.Part.Position - position).Magnitude
end

-- The gate `gateId` in the player's zone (else any with that id), nearest to the player.
local function findGate(player: Player, gateId: any): Gate?
	if type(gateId) ~= "string" or #gateId > 64 then
		return nil
	end
	scanGates()
	local root = rootOf(player)
	local zoneId = player:GetAttribute("OnlineZone")
	local best, bestDistance = nil, math.huge
	for _, gate in gates do
		if gate.GateId == gateId and (zoneId == nil or gate.ZoneId == zoneId) then
			local distance = if root then gateDistance(gate, root.Position) else 0
			if distance < bestDistance then
				best, bestDistance = gate, distance
			end
		end
	end
	return best
end

local function gateName(gate: Gate): string
	local ok, zone = call(getWorld(), "GetZone", gate.ZoneId)
	local data = ok and type(zone) == "table" and zone.Gate
	if type(data) == "table" and data.Id == gate.GateId and type(data.Name) == "string" then
		return data.Name
	end
	return realmName(gate.RealmId)
end

-- The gate's recommended level: the zone data's Gate.RecommendedLevel (or Gates[i]), else the zone's top level.
local function recommendedLevel(gate: Gate): number
	local okZone, zone = call(getWorld(), "GetZone", gate.ZoneId)
	zone = if okZone and type(zone) == "table" then zone else nil
	local zonesFolder = ReplicatedStorage:FindFirstChild("Shared")
	zonesFolder = zonesFolder and zonesFolder:FindFirstChild("Online")
	zonesFolder = zonesFolder and zonesFolder:FindFirstChild("Zones")
	local module = zonesFolder and zonesFolder:FindFirstChild(gate.ZoneId)
	if module and module:IsA("ModuleScript") then
		local ok, data = pcall(require, module)
		if ok and type(data) == "table" then
			local list = if type(data.Gates) == "table" then data.Gates else { data.Gate }
			for _, entry in list do
				if type(entry) == "table" and entry.Id == gate.GateId and type(entry.RecommendedLevel) == "number" then
					return entry.RecommendedLevel
				end
			end
		end
	end
	if zone and type(zone.LevelMax) == "number" then
		return zone.LevelMax
	end
	return 1
end

-- Where players come back out: in front of the doorway (the marker faces out along its look vector), facing out.
local function returnPoint(gate: Gate): (Vector3, Vector3)
	local part = gate.Part
	local out = flat(part.CFrame.LookVector)
	out = if out.Magnitude > 0.01 then out.Unit else Vector3.zAxis
	return part.Position + out * (part.Size.Z / 2 + 10), out
end

----------------------------------------------------------------------------------------------------
-- Runs
----------------------------------------------------------------------------------------------------

type Entry = {
	Player: Player,
	PrevChampion: any,
	LeftWorld: boolean,
	Loot: { any },
	Gold: number,
	Xp: number,
	Settled: boolean,
}
type RunInfo = {
	RunId: number?,
	RealmId: string,
	Gate: Gate?, -- nil only for a Dungeon Finder group whose dungeon's gate isn't built (its Returns carry everyone home)
	Level: number,
	ReturnPosition: Vector3?,
	ReturnFacing: Vector3?,
	Entries: { [Player]: Entry },
	Returns: { [Player]: { ZoneId: string?, Position: Vector3?, Facing: Vector3? } }?, -- Finder: where each one queued
	Name: string?,
	Finished: ((runId: number, victory: boolean, players: { Player }) -> ())?,
	Scripted: boolean?, -- the raid (RaidService's Online hooks): its own entrances and funnel, not the Dungeon one
	Warden: Model?, -- the realm boss once it has risen (its entrance played)
	StartedAt: number?, -- os.clock() when the run was launched (the fastest-clear boards)
}

local infoOf: { [Player]: RunInfo } = {} -- players in (or entering) an Online dungeon run
local infoByRun: { [number]: RunInfo } = {}
local starting: { [Player]: boolean } = {}
local cooldown: { [Player]: number } = {} -- no doorway prompt before this os.clock()
local insideGate: { [Player]: string } = {} -- the gate whose doorway the player stood in last tick

local function inRun(player: Player): boolean
	if infoOf[player] or starting[player] then
		return true
	end
	local ok, result = call(getTrials(), "IsInRun", player)
	return ok and result == true
end

-- Two players share a party: the in-game party (PartyService's player attribute PartyId) when either is in one, else
-- the Roblox Party API (non-empty Player.PartyId properties match; pcall'd: older clients / Studio may not have it).
local function sameParty(a: Player, b: Player): boolean
	local ga, gb = a:GetAttribute("PartyId"), b:GetAttribute("PartyId")
	if (typeof(ga) == "string" and ga ~= "") or (typeof(gb) == "string" and gb ~= "") then
		return ga == gb
	end
	local ok, same = pcall(function()
		local pa, pb = (a :: any).PartyId, (b :: any).PartyId
		return typeof(pa) == "string" and pa ~= "" and pa == pb
	end)
	return ok and same == true
end

-- The party for `player` at `gate`: them first, then the nearest members of their Roblox party in the world within
-- PARTY_RADIUS (strangers standing near the gate are never pulled in).
local function gatherParty(player: Player, gate: Gate): { Player }
	local list = { player }
	local others = {}
	for _, other in Players:GetPlayers() do
		if other ~= player and sameParty(player, other) and other:GetAttribute("InWorld") == true and alive(other) and not inRun(other) then
			local root = rootOf(other)
			local distance = if root then gateDistance(gate, root.Position) else math.huge
			if distance <= PARTY_RADIUS then
				table.insert(others, { Player = other, Distance = distance })
			end
		end
	end
	table.sort(others, function(a, b)
		return a.Distance < b.Distance
	end)
	for _, entry in others do
		if #list >= MAX_PARTY then
			break
		end
		table.insert(list, entry.Player)
	end
	return list
end

local function partyLevel(party: { Player }): number
	local total = 0
	for _, p in party do
		total += heroLevel(p)
	end
	return math.max(math.floor(total / math.max(#party, 1) + 0.5), 1)
end

local function sendPrompt(player: Player, gate: Gate)
	local party = gatherParty(player, gate)
	local members = {}
	for _, p in party do
		table.insert(members, { UserId = p.UserId, Name = p.DisplayName, ChampionId = heroChampion(p), Level = heroLevel(p) })
	end
	fire(player, "DungeonPrompt", {
		GateId = gate.GateId,
		ZoneId = gate.ZoneId,
		Name = gateName(gate),
		Realm = realmName(gate.RealmId),
		RealmId = gate.RealmId,
		RecommendedLevel = recommendedLevel(gate),
		Level = partyLevel(party),
		PartyMembers = members,
	})
end

-- Obols -> gold (once per player per run); the amount.
local function settle(info: RunInfo, entry: Entry, obols: number): number
	if entry.Settled then
		return 0
	end
	entry.Settled = true
	local gold = math.floor(math.max(obols, 0) * OBOL_GOLD * power(info.Level) + 0.5)
	if gold > 0 then
		local ok, added = call(getInventory(), "AddGold", entry.Player, gold)
		if ok and added == true then
			entry.Gold += gold
			return gold
		end
	end
	return 0
end

local RARITY_RANK = { Common = 1, Magic = 2, Rare = 3, Legendary = 4, Set = 5, Mythic = 6 }

local function lootShown(entry: Entry): { any }
	local list = table.clone(entry.Loot)
	table.sort(list, function(a, b)
		return (RARITY_RANK[a.Rarity] or 0) > (RARITY_RANK[b.Rarity] or 0)
	end)
	while #list > MAX_LOOT_SHOWN do
		table.remove(list)
	end
	return list
end

local function forget(player: Player)
	local info = infoOf[player]
	infoOf[player] = nil
	starting[player] = nil
	if info then
		info.Entries[player] = nil
		if next(info.Entries) == nil and info.RunId then
			infoByRun[info.RunId] = nil
		end
	end
end

-- The Dungeon funnel (Telemetry, wave 9): 1 Queued (a gate here; FinderService logs it for Finder queues) ·
-- 2 Entered · 3 Warden · 4 Cleared. Not for the raid (RaidService has its own).
local function dungeonFunnel(players: { Player }, step: number, fields: any?)
	local telemetry = getTelemetry()
	for _, p in players do
		call(telemetry, "Funnel", p, "Dungeon", step, nil, fields)
	end
end

local function endFunnel(player: Player)
	call(getTelemetry(), "EndFunnel", player, "Dungeon")
end

local function runPlayers(info: RunInfo): { Player }
	local list = {}
	for player in info.Entries do
		if player.Parent == Players and (info.RunId == nil or player:GetAttribute("TrialRunId") == info.RunId) then
			table.insert(list, player)
		end
	end
	return list
end

-- The realm boss (the warden) has risen in one of our runs: its entrance (BossIntroService: the short camera swing
-- the first time a hero meets it, the name card after) and the funnel's Warden step. MobService parents a mob with
-- its attributes already set (Boss, OnlineRun, RunId); the entrance waits a frame for it to be registered (stun).
local function onMobAdded(model: Instance)
	if not model:IsA("Model") or model:GetAttribute("Boss") ~= true or model:GetAttribute("OnlineRun") ~= true then
		return
	end
	if model:GetAttribute("MobSummoned") == true then
		return
	end
	local runId = model:GetAttribute("RunId")
	local info = if typeof(runId) == "number" then infoByRun[runId] else nil
	if not info or info.Scripted or info.Warden then
		return
	end
	info.Warden = model :: Model
	task.defer(function()
		if not model.Parent then
			return
		end
		local players = runPlayers(info)
		local mobId = model:GetAttribute("MobId")
		local key = if type(mobId) == "string" then mobId else model.Name
		call(getIntro(), "Play", players, key, model.Name, model, { MobId = key })
		dungeonFunnel(players, 3)
	end)
end

local function watchMobs()
	local function hookFolder(folder: Instance)
		folder.ChildAdded:Connect(function(child)
			local ok, err = pcall(onMobAdded, child)
			if not ok then
				warnOnce("warden" .. tostring(err), `warden entrance failed: {err}`)
			end
		end)
	end
	local function hookTrials(trials: Instance)
		local mobs = trials:FindFirstChild("Mobs")
		if mobs then
			hookFolder(mobs)
		end
		trials.ChildAdded:Connect(function(child)
			if child.Name == "Mobs" and child:IsA("Folder") then
				hookFolder(child)
			end
		end)
	end
	local trials = workspace:FindFirstChild("Trials")
	if trials then
		hookTrials(trials)
	end
	workspace.ChildAdded:Connect(function(child)
		if child.Name == "Trials" and child:IsA("Folder") then
			hookTrials(child)
		end
	end)
end

-- TrialService hooks (run.Online.*) for one run.
local function hooks(info: RunInfo)
	local h = {}
	info.StartedAt = os.clock() -- hooks() is built right before TrialService.StartOnlineRun

	-- right before the run body spawns: out of the world (no lobby body), remembering the lobby champion
	function h.Enter(player: Player)
		local entry = info.Entries[player]
		if not entry then
			return
		end
		call(getWorld(), "LeaveWorld", player, false)
		entry.LeftWorld = true
		entry.PrevChampion = player:GetAttribute("ChampionId") -- leaving the world restored the lobby pick
		insideGate[player] = nil
	end

	function h.Character(player: Player, character: Model)
		local loadout = getLoadout()
		if loadout then
			call(loadout, "Apply", player, character)
		end
	end

	-- the run ends (victory or wipe): gold for obols, DungeonCleared, the per-player results
	function h.Finish(run: any, victory: boolean, members: { any })
		local lootBy, goldBy, xpBy = {}, {}, {}
		for _, member in members do
			local player = member.Player
			local entry = player and info.Entries[player]
			if entry then
				settle(info, entry, tonumber(member.Obols) or 0)
				local key = tostring(player.UserId)
				lootBy[key] = lootShown(entry)
				goldBy[key] = entry.Gold
				xpBy[key] = entry.Xp
				if victory then
					DungeonGateService.DungeonCleared:Fire(player, info.RealmId)
				end
				if not info.Scripted then
					if victory then
						dungeonFunnel({ player }, 4)
						call(getTelemetry(), "Progression", player, "DungeonClear", info.RealmId, `Level - {info.Level}`)
					end
					endFunnel(player)
				end
			end
		end
		if victory and not info.Scripted and info.StartedAt then
			local cleared = {}
			for _, member in members do
				if member.Player and info.Entries[member.Player] then
					table.insert(cleared, member.Player)
				end
			end
			if #cleared > 0 then
				call(getBoards(), "SubmitClear", cleared, "Dungeon", info.RealmId, os.clock() - info.StartedAt)
			end
		end
		if info.Finished and info.RunId then
			local players = {}
			for _, member in members do
				if member.Player then
					table.insert(players, member.Player)
				end
			end
			local okDone, err = pcall(info.Finished, info.RunId, victory, players)
			if not okDone then
				warnOnce("finished" .. tostring(err), `group run Finished hook failed: {err}`)
			end
		end
		return {
			Loot = lootBy,
			Gold = goldBy,
			Xp = xpBy,
			ReturnTo = if info.Gate then gateName(info.Gate) else (info.Name or realmName(info.RealmId)),
		}
	end

	-- the player leaves the run (early, from the results, or at EndDelay): spoils, then back to the gate
	function h.Exit(player: Player, member: any, run: any): boolean
		local entry = info.Entries[player]
		if not entry then
			return false -- not ours any more: TrialService's lobby fallback
		end
		settle(info, entry, tonumber(member and member.Obols) or 0)
		endFunnel(player) -- left before (or after) the end: the next run is a new funnel session
		local world = getWorld()
		local handled = true
		if entry.LeftWorld then
			local loot = getLoot()
			if loot then
				call(loot, "CollectAll", player)
			end
			if entry.PrevChampion ~= nil then
				player:SetAttribute("ChampionId", entry.PrevChampion) -- so the world remembers the lobby pick again
			end
			-- a Dungeon Finder group goes back where each one queued; a gate party back to the gate
			local home = info.Returns and info.Returns[player]
			local zoneId = (home and home.ZoneId) or (info.Gate and info.Gate.ZoneId) or player:GetAttribute("OnlineZone")
			local position = (home and home.Position) or info.ReturnPosition
			local facing = (home and home.Facing) or info.ReturnFacing
			local ok, back = call(world, "ReturnToWorld", player, zoneId, position, facing)
			if not (ok and back == true) then
				-- an older WorldService without ReturnToWorld: plain EnterWorld (the saved waypoint)
				call(world, "EnterWorld", player)
				local okIn, isIn = call(world, "IsInWorld", player)
				handled = okIn and isIn == true
			end
		else
			-- never left the world (the dungeon failed to build): nothing to undo
			unprotect(player)
		end
		cooldown[player] = os.clock() + PROMPT_COOLDOWN
		forget(player)
		return handled
	end

	return h
end

local function startDungeon(player: Player, gate: Gate)
	if starting[player] or inRun(player) then
		return
	end
	if player:GetAttribute("InWorld") ~= true or not alive(player) then
		return
	end
	local trials = getTrials()
	if not trials or type(trials.StartOnlineRun) ~= "function" then
		toast(player, "The gate is sealed (dungeons are unavailable).", "Warn")
		return
	end
	local party = gatherParty(player, gate)
	local level = partyLevel(party)
	local position, facing = returnPoint(gate)
	local info: RunInfo = {
		RunId = nil,
		RealmId = gate.RealmId,
		Gate = gate,
		Level = level,
		ReturnPosition = position,
		ReturnFacing = facing,
		Entries = {},
	}
	local champions = {}
	local name = gateName(gate)
	for _, p in party do
		starting[p] = true
		infoOf[p] = info
		info.Entries[p] = { Player = p, PrevChampion = nil, LeftWorld = false, Loot = {}, Gold = 0, Xp = 0, Settled = false }
		champions[p] = heroChampion(p)
		protect(p, ENTRY_PROTECTION) -- nothing in the world kills them while the dungeon builds
		fire(p, "DungeonEntering", { GateId = gate.GateId, Name = name, Realm = realmName(gate.RealmId) })
		if p ~= player then
			toast(p, `{player.DisplayName} opened {name}: your party goes in.`, "Info")
		end
	end
	local opts = hooks(info)
	opts.Level = level
	opts.MobPower = mobPower(level)
	opts.Champions = champions
	opts.ReturnTo = { ZoneId = gate.ZoneId, GateId = gate.GateId, Position = position, Facing = facing }
	dungeonFunnel(party, 1, { `Dungeon - {gate.RealmId}`, "Source - Gate", `Party - {#party}` })
	local ok, result, reason, runId = pcall(trials.StartOnlineRun, party, gate.RealmId, opts)
	for _, p in party do
		starting[p] = nil
	end
	if ok and result == true and typeof(runId) == "number" then
		info.RunId = runId
		infoByRun[runId] = info
		dungeonFunnel(party, 2)
		return
	end
	if not ok then
		warn(`[DungeonGateService] StartOnlineRun failed: {result}`)
	end
	for _, p in party do
		-- still in the world: nothing happened (a failed build's Exit has already cleaned up those it reached)
		if infoOf[p] == info and not info.Entries[p].LeftWorld then
			forget(p)
			unprotect(p)
		end
		toast(p, if ok and type(reason) == "string" then reason else "The gate would not open.", "Warn")
	end
end

----------------------------------------------------------------------------------------------------
-- Kills: XP for the party, the realm boss's guaranteed rolls
----------------------------------------------------------------------------------------------------

local function scatter(center: Vector3): Vector3
	local angle = math.random() * math.pi * 2
	local radius = 2 + math.random() * 4
	return center + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
end

local function dropEcho(player: Player, position: Vector3, level: number)
	local opts = { Boss = true, Level = level, Source = "Dungeon", Guaranteed = true }
	for _, pair in { { getLoot(), "DropEcho" }, { getLoadout(), "GrantEcho" }, { getLoadout(), "DropEcho" } } do
		local module, fn = pair[1], pair[2]
		if module and type(module[fn]) == "function" then
			call(module, fn, player, position, opts)
			return
		end
	end
	warnOnce("echo", "no Echo hook (LootService.DropEcho / LoadoutService.GrantEcho) yet: dungeon bosses drop no Echo")
end

local function bossRewards(info: RunInfo, player: Player, center: Vector3)
	local items = getItems()
	local stats = {}
	local okStats, sheet = call(getGear(), "GetStats", player)
	if okStats and type(sheet) == "table" then
		stats = sheet
	end
	local ok, item = call(items, "RollDrop", info.Level, {
		MinRarity = "Legendary",
		Boss = true,
		MagicFind = stats.MagicFind or 0,
		ChampionId = heroChampion(player),
	})
	if ok and type(item) == "table" then
		call(getLoot(), "Drop", player, "Item", item, scatter(center))
		toast(player, `The {realmName(info.RealmId)} yields a legendary prize!`, "Loot")
	end
	dropEcho(player, scatter(center), info.Level)
end

local function onMobDied(model: Model, killer: Model?, mobId: string?, runId: any)
	if typeof(model) ~= "Instance" or model:GetAttribute("OnlineRun") ~= true then
		return
	end
	local info = if typeof(runId) == "number" then infoByRun[runId] else nil
	if not info then
		return
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	local center = if root and root:IsA("BasePart") then root.Position - Vector3.new(0, root.Size.Y / 2, 0) else nil
	local lev = getLeveling()
	local mobLevel = model:GetAttribute("MobLevel")
	local cost = 1
	if lev and type(lev.MobCost) == "function" then
		local ok, result = pcall(lev.MobCost, if type(mobId) == "string" then mobId else model:GetAttribute("MobId"))
		cost = if ok and type(result) == "number" then result else 1
	end
	local elite = model:GetAttribute("Elite")
	local boss = model:GetAttribute("Boss") == true
	local opts = {
		Elite = elite ~= nil and elite ~= false and elite ~= "",
		Boss = boss,
		Summoned = model:GetAttribute("MobSummoned") == true,
	}
	for player, entry in info.Entries do
		if player.Parent ~= Players or player:GetAttribute("TrialRunId") ~= runId then
			continue
		end
		local level = heroLevel(player)
		if lev and type(lev.MobXp) == "function" then
			local okXp, xp = pcall(lev.MobXp, cost, if type(mobLevel) == "number" then mobLevel else info.Level, level, opts)
			if okXp and type(xp) == "number" and xp > 0 then
				local okAdd, added = call(getProgression(), "AddXp", player, xp, center)
				if okAdd and type(added) == "number" then
					entry.Xp += added
				end
			end
		end
		if boss and not opts.Summoned and center then
			local ok, err = pcall(bossRewards, info, player, center)
			if not ok then
				warnOnce("boss" .. tostring(err), `boss rewards failed: {err}`)
			end
		end
	end
end

-- LootService.DropListeners: remember what dropped for a run player (the results screen) and the gold piles
local function onDrop(player: Player, view: any)
	local info = infoOf[player]
	local entry = info and info.Entries[player]
	if not entry or player:GetAttribute("InOnlineRun") ~= true or type(view) ~= "table" then
		return
	end
	if view.Kind == "Item" and type(view.Item) == "table" then
		table.insert(entry.Loot, view.Item)
	elseif view.Kind == "Gold" and type(view.Amount) == "number" then
		entry.Gold += view.Amount
	end
end

----------------------------------------------------------------------------------------------------
-- Doorways (prompt on walking in)
----------------------------------------------------------------------------------------------------

local function doorwayTick()
	local t = os.clock()
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("InWorld") ~= true or starting[player] or infoOf[player] then
			insideGate[player] = nil
			continue
		end
		local root = rootOf(player)
		if not root then
			continue
		end
		local zoneId = player:GetAttribute("OnlineZone")
		local here: Gate? = nil
		for _, gate in gates do
			if (zoneId == nil or gate.ZoneId == zoneId) and gate.Part.Parent and inDoorway(gate, root.Position) then
				here = gate
				break
			end
		end
		local before = insideGate[player]
		insideGate[player] = if here then here.Key else nil
		if here and before ~= here.Key and t >= (cooldown[player] or 0) and alive(player) then
			sendPrompt(player, here)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Actions, API, Start
----------------------------------------------------------------------------------------------------

local function onOpenGate(player: Player, gateId: any)
	if player:GetAttribute("InWorld") ~= true or inRun(player) then
		return
	end
	local gate = findGate(player, gateId)
	local root = rootOf(player)
	if gate and root and gateDistance(gate, root.Position) <= USE_RANGE + 2 then
		sendPrompt(player, gate)
	end
end

local function onEnterDungeon(player: Player, gateId: any)
	local gate = findGate(player, gateId)
	local root = rootOf(player)
	if not gate or not root then
		return
	end
	if gateDistance(gate, root.Position) > ENTER_RANGE then
		toast(player, "Move closer to the gate.", "Warn")
		return
	end
	startDungeon(player, gate)
end

-- Group content (Services/Online/FinderService, ONLINE.md "Dungeon Finder"): an Online dungeon run of `realmId` for a
-- matched group, wherever its players stand. extra (all optional): AllyBots (TrialService opts: the companions
-- filling missing roles), Bot (Online.Bot hook), Hooks ({ Room, Wipe }: more TrialService Online hooks), Returns ({ [Player] = { ZoneId, Position, Facing } }: where each goes
-- back to; default the realm's gate), Name (the results' "return to"), Finished(runId, victory, players).
-- Returns (ok, reason?, runId?).
function DungeonGateService.StartGroupRun(players: { Player }, realmId: string, extra: { [string]: any }?): (boolean, string?, number?)
	local options = extra or {}
	local trials = getTrials()
	if not trials or type(trials.StartOnlineRun) ~= "function" then
		return false, "Dungeons are unavailable."
	end
	scanGates()
	local gate: Gate? = nil
	for _, g in gates do
		if g.RealmId == realmId then
			gate = g
			break
		end
	end
	local party = {}
	for _, p in players do
		if typeof(p) == "Instance" and p:IsA("Player") and p.Parent == Players and not inRun(p) then
			table.insert(party, p)
		end
	end
	if #party == 0 then
		return false, "Nobody to send."
	end
	local level = partyLevel(party)
	local position, facing = nil, nil
	if gate then
		position, facing = returnPoint(gate)
	end
	local name = options.Name or (if gate then gateName(gate) else realmName(realmId))
	local info: RunInfo = {
		RunId = nil,
		RealmId = realmId,
		Gate = gate,
		Level = level,
		ReturnPosition = position,
		ReturnFacing = facing,
		Entries = {},
		Returns = if type(options.Returns) == "table" then options.Returns else nil,
		Name = name,
		Finished = if type(options.Finished) == "function" then options.Finished else nil,
		Scripted = type(options.Hooks) == "table" and type(options.Hooks.Room) == "function",
	}
	local champions = {}
	for _, p in party do
		starting[p] = true
		infoOf[p] = info
		info.Entries[p] = { Player = p, PrevChampion = nil, LeftWorld = false, Loot = {}, Gold = 0, Xp = 0, Settled = false }
		champions[p] = heroChampion(p)
		protect(p, ENTRY_PROTECTION)
		fire(p, "DungeonEntering", { GateId = if gate then gate.GateId else realmId, Name = name, Realm = realmName(realmId) })
	end
	local opts = hooks(info)
	opts.Level = level
	opts.MobPower = mobPower(level)
	opts.Champions = champions
	opts.AllyBots = if type(options.AllyBots) == "table" then options.AllyBots else nil
	opts.Bot = if type(options.Bot) == "function" then options.Bot else nil
	-- the raid (RaidService): its scripted rooms and wipes (TrialService's Online.Room / Online.Wipe)
	if type(options.Hooks) == "table" then
		for key, fn in options.Hooks do
			if type(fn) == "function" and opts[key] == nil then
				opts[key] = fn
			end
		end
	end
	opts.MaxPartySize = #party
	if gate then
		opts.ReturnTo = { ZoneId = gate.ZoneId, GateId = gate.GateId, Position = position, Facing = facing }
	end
	local ok, result, reason, runId = pcall(trials.StartOnlineRun, party, realmId, opts)
	for _, p in party do
		starting[p] = nil
	end
	if ok and result == true and typeof(runId) == "number" then
		info.RunId = runId
		infoByRun[runId] = info
		if not info.Scripted then
			dungeonFunnel(party, 2, { `Dungeon - {realmId}`, "Source - Finder", `Party - {#party}` })
		end
		return true, nil, runId
	end
	if not ok then
		warn(`[DungeonGateService] StartOnlineRun (group) failed: {result}`)
	end
	for _, p in party do
		if infoOf[p] == info and not info.Entries[p].LeftWorld then
			forget(p)
			unprotect(p)
		end
	end
	return false, if ok and type(reason) == "string" then reason else "The dungeon would not open."
end

function DungeonGateService.IsInDungeon(player: Player): boolean
	return infoOf[player] ~= nil
end

function DungeonGateService.Gates(): { any }
	scanGates()
	local list = {}
	for _, gate in gates do
		table.insert(list, { GateId = gate.GateId, ZoneId = gate.ZoneId, RealmId = gate.RealmId, Position = gate.Part.Position })
	end
	return list
end

local started = false
function DungeonGateService.Start()
	if started then
		return
	end
	started = true

	local net = getNet()
	if net and type(net.On) == "function" then
		net.On("OpenGate", onOpenGate)
		net.On("EnterDungeon", onEnterDungeon)
	else
		warn("[DungeonGateService] OnlineNet unavailable: dungeon gates can't be used this session.")
	end

	-- the realm boss's entrance (wave 9): watch Workspace.Trials.Mobs for it
	watchMobs()

	-- MobService / LootService may start after us: hook them once they're there
	task.defer(function()
		local mobs = getMobs()
		if mobs and type(mobs.Died) == "table" and type(mobs.Died.Connect) == "function" then
			mobs.Died:Connect(onMobDied)
		else
			warnOnce("mobs", "MobService.Died unavailable: dungeon kills give no XP")
		end
		local loot = getLoot()
		if loot and type(loot.DropListeners) == "table" then
			table.insert(loot.DropListeners, onDrop)
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		forget(player)
		cooldown[player] = nil
		insideGate[player] = nil
	end)

	local scanClock, doorClock = math.huge, 0
	RunService.Heartbeat:Connect(function(dt)
		scanClock += dt
		doorClock += dt
		if scanClock >= 3 then
			scanClock = 0
			local ok, err = pcall(scanGates)
			if not ok then
				warnOnce("scan", `gate scan failed: {err}`)
			end
		end
		if doorClock >= 0.25 then
			doorClock = 0
			if next(gates) ~= nil then
				local ok, err = pcall(doorwayTick)
				if not ok then
					warnOnce("door" .. tostring(err), `doorway check failed: {err}`)
				end
			end
		end
	end)

	local training = getTraining()
	if training and type(training.RegisterDebugCommand) == "function" then
		-- DungeonEnter(player?, gateId?): an Online run from the player's zone gate wherever they stand (Studio tests)
		pcall(training.RegisterDebugCommand, "DungeonEnter", function(playerName: any, gateId: any)
			local target = if type(playerName) == "string" and playerName ~= "" then Players:FindFirstChild(playerName) else Players:GetPlayers()[1]
			if not target or not target:IsA("Player") then
				return "no player"
			end
			scanGates()
			local gate: Gate? = nil
			for _, g in gates do
				if (gateId == nil or g.GateId == gateId) and (target:GetAttribute("OnlineZone") == nil or g.ZoneId == target:GetAttribute("OnlineZone")) then
					gate = g
					break
				end
			end
			if not gate then
				return "no gate (enter the world first)"
			end
			task.spawn(startDungeon, target :: Player, gate)
			return gate.Key
		end)
	end
end

return DungeonGateService
