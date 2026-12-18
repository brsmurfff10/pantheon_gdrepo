-- Pantheon Online Rifts, rift leaderboards and seasons (roblox/ONLINE.md "Endgame loops"; numbers in
-- Shared/Online/Rifts, seasons in Shared/Online/Seasons). Client: Controllers/Online/RiftUi.
--
-- The obelisk: Seshat (Shared/Online/Npcs "RiftWarden", NpcService) stands in Helios' Rest; her dialog's "Open the Rift
-- Obelisk" sends OnlineEvent "OpenScreen" { Screen = "Rift" } and RiftUi asks for "RiftInfo". This service builds the
-- obelisk itself (a glowing stone beside her; decoration, Workspace.World.<zone>.RiftObelisk) once her anchor exists.
--
-- A rift: TrialService.StartOnlineRun (the dungeon gates' tech, DungeonGateService) on a random realm of Rifts.Realms,
-- for the opener plus their party (PartyId; else the Roblox party) in the world, alive, within Rifts.PartyRadius of the
-- obelisk (up to Config.Trials.MaxPartySize). Its opts add MobHealthPower / MobDamagePower = the party's level power x
-- Rifts.HealthScale / DamageScale(tier) (TrialService.scaling) and the usual Online hooks (Enter / Character / Finish /
-- Exit, as DungeonGateService's: out of the world while inside, back in front of the obelisk at the end, obols become
-- gold, ground loot is collected).
--   timer      starts when the dungeon is built; Rifts.TimeLimit. Past it the rift goes on (half rewards, no unlock);
--              at twice the limit it collapses (a loss)
--   progress   MobService.Died for the run's mobs: Leveling.MobCost x ProgressPerCost (x EliteMult elites, 0 summoned);
--              goal Rifts.Goal(party size). Full: the Rift Guardian (a Myth boss of Rifts.GuardianPool that MobService
--              knows) is spawned beside a living party member (RunId = the run: telegraphs reach the party, it is
--              despawned with the run; OnlineRun: LootService drops for it). The dungeon's own warden (Boss) counts as
--              the guardian too.
--   XP         every kill pays every player still in the run (Leveling.MobXp, as DungeonGateService); at the level cap
--              it becomes Paragon XP (ProgressionService.OverflowXp)
--   clear      the guardian (or the warden) dies: per player Rifts.Rewards(tier, inTime): XP (a fraction of the hero's
--              XpToNext), gold, items (ItemService.RollDrop, the first at MinRarity) dropped at the guardian (collected
--              at the exit), Essence, crafting materials when a profession service exists (guarded); in time: tiers
--              unlocked (Rifts.Unlocks), best clear, leaderboards, season milestones. Then TrialService.EndOnlineRun
--              shows the results screen.
-- Hero data: Hero.Endgame.Rift / .Seasons (Services/Online/EndgameData).
--
-- Leaderboards: OrderedDataStores (user ids as keys, value Rifts.Score(tier, seconds): higher tier first, then the
-- faster time), "RiftLadder_v1" (all time) and "RiftLadder_v1_<seasonId>" (the season's ladder), scope "All" or
-- "Class_<classId>". Writes: UpdateAsync keeping the max, only when a hero beats their own best, pcall'd with retries
-- and the request budget checked; reads: GetSortedAsync(false, 50), cached RiftLadderCacheTtl (60) seconds per board.
-- Studio without Config.Online.PersistInStudio (as ProfileService), or when the stores are unavailable: in-memory
-- boards for the session.
-- Player attributes during a rift: RiftTier, RiftEndsAt (server time, workspace:GetServerTimeNow()), RiftStartedAt,
--   RiftProgress (0..1), RiftGuardian (true once summoned), RiftDone (true once cleared).
--
-- OnlineAction handled: RiftInfo, RiftStart(tier), RiftLeaderboard(board ("All" | classId), season (bool)).
-- OnlineEvent fired: "RiftInfo" { Max, Best, BestTime, Clears, Level, MinLevel, MaxTier, TimeLimit, Near, InRift,
--   Class, Party = {{ Name, Level, Class }}, Season = { Id, Name, Theme, Starts, Ends, Best, BestTime, Milestones =
--   {{ Tier, Text, Claimed }} }?, NextSeason = { Id, Name, Starts }? }, "RiftEntering" { Tier, Realm },
--   "RiftStarted" { Tier, EndsAt, Goal }, "RiftGuardian" { Name }, "RiftResult" { Tier, Time, InTime, Failed?, Max,
--   Gold, Xp, Items, Essence, Materials, NewBest, SeasonRewards = { text } }, "RiftLeaderboard" { Board, Season,
--   SeasonName?, Entries = {{ Rank, UserId, Name, Tier, Time }}, Mine = { Tier, Time }?, Live (persisted) }, "Toast".
-- API: RiftService.Start(), RiftService.IsInRift(player) -> boolean, RiftService.Submit(player, tier, seconds, class).
-- Debug (TrainingService.RegisterDebugCommand): RiftStart(tier?, playerName?) (anywhere; no level / unlock / obelisk
--   checks), RiftComplete(playerName?, seconds?) (clears the player's rift now, in time unless seconds says otherwise),
--   SetSeason(seasonId | "clear").

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")

local Config = require(ReplicatedStorage.Shared.Config)
local Rifts = require(ReplicatedStorage.Shared.Online.Rifts)
local Seasons = require(ReplicatedStorage.Shared.Online.Seasons)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local OnlineNet = require(script.Parent.OnlineNet)
local EndgameData = require(script.Parent.EndgameData)

local Services = script.Parent.Parent

local getProfile = OnlineNet.Lazy("Online/ProfileService")
local getWorld = OnlineNet.Lazy("Online/WorldService")
local getLoot = OnlineNet.Lazy("Online/LootService")
local getItems = OnlineNet.Lazy("Online/ItemService")
local getInventory = OnlineNet.Lazy("Online/InventoryService")
local getProgression = OnlineNet.Lazy("Online/ProgressionService")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getLoadout = OnlineNet.Lazy("Online/LoadoutService")
local getNpcs = OnlineNet.Lazy("Online/NpcService")
local getCosmetics = OnlineNet.Lazy("Online/CosmeticService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getCraft = OnlineNet.Lazy("Online/CraftService") -- shards and set pieces (the Forge), when present
local getTrials = OnlineNet.Lazy("Trials/TrialService")
local getMobs = OnlineNet.Lazy("Trials/MobService")
local getCombat = OnlineNet.Lazy("CombatService")
local getStates = OnlineNet.Lazy("CharacterStateService")
local getTraining = OnlineNet.Lazy("TrainingService")

local RiftService = {}

local online = (Config :: any).Online or {}
local MAX_PARTY = (Config.Trials and Config.Trials.MaxPartySize) or 4
local OBOL_GOLD = if type(online.DungeonObolGold) == "number" then online.DungeonObolGold else 0.5
local ENTRY_PROTECTION = 20
local LADDER_STORE = "RiftLadder_v1"
local LADDER_SIZE = 50
local LADDER_TTL = if type(online.RiftLadderCacheTtl) == "number" then online.RiftLadderCacheTtl else 60
local LADDER_COOLDOWN = 1.5 -- seconds between a player's leaderboard requests
local MAX_LOOT_SHOWN = 16
local RARITY_RANK = { Common = 1, Magic = 2, Rare = 3, Legendary = 4, Set = 5, Mythic = 6 }

local Classes: any = nil
local Realms: any = nil
local MobsData: any = nil
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Online.Classes)
	Classes = if ok then result else nil
	local okR, realms = pcall(require, ReplicatedStorage.Shared.Trials.Realms)
	Realms = if okR then realms else nil
	local okM, mobs = pcall(require, ReplicatedStorage.Shared.Trials.Mobs)
	MobsData = if okM then mobs else nil
end

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(`[RiftService] {message}`)
	end
end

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

local function toast(player: Player, text: string, kind: string?)
	OnlineNet.Toast(player, text, kind)
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

----------------------------------------------------------------------------------------------------
-- Heroes
----------------------------------------------------------------------------------------------------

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

local function heroLevel(player: Player): number
	local hero = EndgameData.Hero(player)
	if hero and type(hero.Level) == "number" then
		return hero.Level
	end
	local attr = player:GetAttribute("OnlineLevel")
	return if type(attr) == "number" then attr else 1
end

local function heroChampion(player: Player): string?
	local hero = EndgameData.Hero(player)
	if hero and type(hero.ChampionId) == "string" then
		return hero.ChampionId
	end
	local attr = player:GetAttribute("ChampionId")
	return if type(attr) == "string" then attr else nil
end

local function heroClass(player: Player): string?
	local hero = EndgameData.Hero(player)
	if hero and Classes and type(Classes.Of) == "function" then
		local ok, id = pcall(Classes.Of, hero)
		if ok and type(id) == "string" then
			return id
		end
	end
	return if hero and type(hero.Class) == "string" then hero.Class else nil
end

local function mobPower(level: number): number
	local ok, result = pcall(Leveling.MobPower, level)
	return if ok and type(result) == "number" then result else Leveling.Power(level)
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

-- Same party: the in-game party (PartyId) when either is in one, else the Roblox Party API (as DungeonGateService).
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

local function inAnyRun(player: Player): boolean
	local ok, result = call(getTrials(), "IsInRun", player)
	return ok and result == true
end

----------------------------------------------------------------------------------------------------
-- The obelisk
----------------------------------------------------------------------------------------------------

local obelisk: Model? = nil

local function obeliskFeet(): Vector3?
	local ok, position = call(getNpcs(), "Position", Rifts.ObeliskNpc)
	return if ok and typeof(position) == "Vector3" then position else nil
end

local function returnPoint(): (Vector3?, Vector3)
	local feet = obeliskFeet()
	if not feet then
		return nil, Vector3.zAxis
	end
	-- a few studs into town (north of the warden), facing the camera side
	return feet + Vector3.new(0, 0, -9), Vector3.zAxis
end

local function nearObelisk(player: Player, range: number): boolean
	local feet = obeliskFeet()
	local root = rootOf(player)
	if not feet or not root then
		return false
	end
	if player:GetAttribute("OnlineZone") ~= nil and player:GetAttribute("OnlineZone") ~= Rifts.ObeliskZone then
		return false
	end
	local d = Vector3.new(root.Position.X - feet.X, 0, root.Position.Z - feet.Z).Magnitude
	return d <= range
end

local function buildObelisk()
	if obelisk and obelisk.Parent then
		return
	end
	local feet = obeliskFeet()
	if not feet then
		return
	end
	local world = workspace:FindFirstChild("World")
	local zoneFolder = world and world:FindFirstChild(Rifts.ObeliskZone)
	if not zoneFolder then
		return
	end
	local colors = Rifts.Colors
	local model = Instance.new("Model")
	model.Name = "RiftObelisk"
	local base = feet + Vector3.new(-9, 0, 3)
	local function part(name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, transparency: number?): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = cf
		p.Color = color
		p.Material = material
		p.Transparency = transparency or 0
		p.Anchored = true
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = false
		p.CastShadow = material ~= Enum.Material.Neon
		p.Parent = model
		return p
	end
	part("Plinth", Vector3.new(7, 1.2, 7), CFrame.new(base + Vector3.new(0, 0.6, 0)), Color3.fromRGB(118, 84, 50), Enum.Material.Sandstone)
	part("Step", Vector3.new(5.4, 0.8, 5.4), CFrame.new(base + Vector3.new(0, 1.6, 0)), Color3.fromRGB(150, 118, 78), Enum.Material.Sandstone)
	local shaft = part("Shaft", Vector3.new(2.6, 13, 2.6), CFrame.new(base + Vector3.new(0, 8.5, 0)), Color3.fromRGB(40, 30, 64), Enum.Material.Slate)
	part("Cap", Vector3.new(2.7, 2.2, 2.7), CFrame.new(base + Vector3.new(0, 16.1, 0)) * CFrame.Angles(0, math.rad(45), 0), colors.RiftDeep, Enum.Material.Glass)
	for i = 0, 3 do
		local angle = math.rad(i * 90)
		local out = Vector3.new(math.sin(angle), 0, math.cos(angle))
		part("Glyph" .. i, Vector3.new(0.5, 9, 0.12), CFrame.lookAt(base + Vector3.new(0, 8.5, 0) + out * 1.32, base + Vector3.new(0, 8.5, 0) + out * 3), colors.Rift, Enum.Material.Neon, 0.15)
	end
	local orb = part("Orb", Vector3.new(1.6, 1.6, 1.6), CFrame.new(base + Vector3.new(0, 18.4, 0)), colors.Rift, Enum.Material.Neon)
	orb.Shape = Enum.PartType.Ball
	local light = Instance.new("PointLight")
	light.Color = colors.Rift
	light.Range = 18
	light.Brightness = 2
	light.Parent = orb
	local motes = Instance.new("ParticleEmitter")
	motes.Color = ColorSequence.new(colors.Rift, Color3.fromRGB(255, 255, 255))
	motes.LightEmission = 1
	motes.Rate = 6
	motes.Lifetime = NumberRange.new(2, 3.5)
	motes.Speed = NumberRange.new(1, 2.5)
	motes.SpreadAngle = Vector2.new(180, 180)
	motes.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) })
	motes.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
	motes.Parent = shaft
	model.PrimaryPart = shaft
	model:SetAttribute("RiftObelisk", true)
	model.Parent = zoneFolder
	obelisk = model
end

----------------------------------------------------------------------------------------------------
-- Leaderboards
----------------------------------------------------------------------------------------------------

local persist = not RunService:IsStudio() or online.PersistInStudio == true
local memoryBoards: { [string]: { [string]: number } } = {} -- "<store>|<scope>" -> { [userId] = score }
local boardCache: { [string]: { At: number, Entries: { any }, Live: boolean } } = {}
local fetching: { [string]: boolean } = {}
local names: { [number]: string } = {}
local lastAsk: { [Player]: number } = {}

local function storeName(seasonId: string?): string
	return if seasonId then `{LADDER_STORE}_{seasonId}` else LADDER_STORE
end

local function scopeName(board: string): string
	return if board == "All" then "All" else "Class_" .. board
end

local function orderedStore(store: string, scope: string): OrderedDataStore?
	if not persist then
		return nil
	end
	local ok, result = pcall(DataStoreService.GetOrderedDataStore, DataStoreService, require(script.Parent.Parent.DataStores).Name(store), scope)
	if not ok then
		warnOnce("store", `OrderedDataStore unavailable ({result}); rift ladders are session-only.`)
		return nil
	end
	return result
end

local function budget(kind: Enum.DataStoreRequestType): boolean
	local ok, value = pcall(DataStoreService.GetRequestBudgetForRequestType, DataStoreService, kind)
	return not ok or value > 0
end

local function nameOf(userId: number): string
	local cached = names[userId]
	if cached then
		return cached
	end
	local player = Players:GetPlayerByUserId(userId)
	if player then
		names[userId] = player.DisplayName
		return player.DisplayName
	end
	local ok, name = pcall(Players.GetNameFromUserIdAsync, Players, userId)
	local result = if ok and type(name) == "string" then name else `#{userId}`
	names[userId] = result
	return result
end

-- Writes `score` for `userId` to one board (keeps the max).
local function writeBoard(store: string, scope: string, userId: number, score: number)
	local key = store .. "|" .. scope
	local memory = memoryBoards[key] or {}
	memoryBoards[key] = memory
	local id = tostring(userId)
	if (memory[id] or 0) < score then
		memory[id] = score
	end
	boardCache[key] = nil
	local ordered = orderedStore(store, scope)
	if not ordered then
		return
	end
	task.spawn(function()
		for attempt = 1, 4 do
			while not budget(Enum.DataStoreRequestType.UpdateAsync) do
				task.wait(2)
			end
			local ok, err = pcall(function()
				(ordered :: OrderedDataStore):UpdateAsync(id, function(old: any)
					if type(old) == "number" and old >= score then
						return nil -- no change
					end
					return score
				end)
			end)
			if ok then
				return
			end
			warnOnce("write" .. tostring(err), `ladder write failed ({err}); retrying`)
			task.wait(2 ^ attempt)
		end
	end)
end

function RiftService.Submit(player: Player, tier: number, seconds: number, class: string?)
	local score = Rifts.Score(tier, seconds)
	names[player.UserId] = player.DisplayName
	local season = Seasons.Current()
	local stores = { storeName(nil) } -- all time, then the season's own ladder
	if season then
		table.insert(stores, storeName(season.Id))
	end
	for _, store in stores do
		writeBoard(store, "All", player.UserId, score)
		if class then
			writeBoard(store, scopeName(class), player.UserId, score)
		end
	end
end

local function readBoard(store: string, scope: string): ({ any }, boolean)
	local key = store .. "|" .. scope
	local cached = boardCache[key]
	if cached and os.clock() - cached.At < LADDER_TTL then
		return cached.Entries, cached.Live
	end
	if fetching[key] then
		-- another request is fetching it: wait for that one (briefly)
		for _ = 1, 40 do
			task.wait(0.25)
			if not fetching[key] then
				break
			end
		end
		local after = boardCache[key]
		if after then
			return after.Entries, after.Live
		end
	end
	fetching[key] = true
	local rows: { { UserId: number, Score: number } } = {}
	local live = false
	local ordered = orderedStore(store, scope)
	if ordered and budget(Enum.DataStoreRequestType.GetSortedAsync) then
		local ok, pages = pcall(function()
			return (ordered :: OrderedDataStore):GetSortedAsync(false, LADDER_SIZE)
		end)
		if ok and pages then
			local okPage, page = pcall(function()
				return (pages :: DataStorePages):GetCurrentPage()
			end)
			if okPage and type(page) == "table" then
				live = true
				for _, entry in page do
					local userId = tonumber(entry.key)
					if userId and type(entry.value) == "number" then
						table.insert(rows, { UserId = userId, Score = entry.value })
					end
				end
			end
		else
			warnOnce("read", `ladder read failed ({pages}); showing this server's scores`)
		end
	end
	-- this session's own scores join in (fresh writes may not be readable yet; Studio has only these)
	local seen: { [number]: number } = {}
	for i, row in rows do
		seen[row.UserId] = i
	end
	for id, score in memoryBoards[key] or {} do
		local userId = tonumber(id) :: number
		local at = seen[userId]
		if at then
			rows[at].Score = math.max(rows[at].Score, score)
		else
			table.insert(rows, { UserId = userId, Score = score })
		end
	end
	table.sort(rows, function(a, b)
		return a.Score > b.Score
	end)
	local entries = {}
	for rank, row in rows do
		if rank > LADDER_SIZE then
			break
		end
		local tier, seconds = Rifts.FromScore(row.Score)
		table.insert(entries, { Rank = rank, UserId = row.UserId, Name = nameOf(row.UserId), Tier = tier, Time = seconds })
	end
	boardCache[key] = { At = os.clock(), Entries = entries, Live = live }
	fetching[key] = nil
	return entries, live
end

local pendingAsk: { [Player]: { any } } = {} -- the latest request made during the cooldown (answered when it ends)

local function onLeaderboard(player: Player, board: any, season: any)
	local t = os.clock()
	local wait = LADDER_COOLDOWN - (t - (lastAsk[player] or 0))
	if wait > 0 then
		local queued = pendingAsk[player] ~= nil
		pendingAsk[player] = { board, season }
		if not queued then
			task.delay(wait, function()
				local args = pendingAsk[player]
				pendingAsk[player] = nil
				if args and player.Parent == Players then
					onLeaderboard(player, args[1], args[2])
				end
			end)
		end
		return
	end
	lastAsk[player] = t
	local boardId = "All"
	if type(board) == "string" and board ~= "All" and Classes and type(Classes.IsValid) == "function" and Classes.IsValid(board) then
		boardId = board
	end
	local current = if season == true then Seasons.Current() else nil
	local entries, live = readBoard(storeName(if current then current.Id else nil), scopeName(boardId))
	local mine = nil
	if current then
		local s = EndgameData.Season(player, current.Id)
		if s and s.Best > 0 then
			mine = { Tier = s.Best, Time = s.BestTime }
		end
	else
		local r = EndgameData.Rift(player)
		if r and r.Best > 0 and (boardId == "All" or r.Class == boardId) then
			mine = { Tier = r.Best, Time = r.BestTime }
		end
	end
	OnlineNet.Fire(player, "RiftLeaderboard", {
		Board = boardId,
		Season = current ~= nil,
		SeasonName = if current then current.Name else nil,
		Entries = entries,
		Mine = mine,
		Live = live,
	})
end

----------------------------------------------------------------------------------------------------
-- Seasons
----------------------------------------------------------------------------------------------------

local function seasonView(player: Player): any?
	local season = Seasons.Current()
	if not season then
		return nil
	end
	local s = EndgameData.Season(player, season.Id)
	local milestones = {}
	for _, m in season.Milestones do
		table.insert(milestones, {
			Tier = m.Tier,
			Text = Seasons.RewardText(m.Reward),
			Claimed = s ~= nil and s.Claimed[tostring(m.Tier)] == true,
		})
	end
	return {
		Id = season.Id,
		Name = season.Name,
		Theme = season.Theme,
		Starts = season.Starts,
		Ends = season.Ends,
		Color = season.Color,
		Best = if s then s.Best else 0,
		BestTime = if s then s.BestTime else 0,
		Milestones = milestones,
	}
end

local function grantSeasonReward(player: Player, reward: { [string]: any }): string
	local kind = reward.Kind
	if kind == "Gold" then
		call(getInventory(), "AddGold", player, reward.Amount)
	elseif kind == "Essence" then
		call(getLoadout(), "AddEssence", player, reward.Amount)
	elseif kind == "Cosmetic" then
		call(getCosmetics(), "Grant", player, reward.Id, "Season")
	elseif kind == "Title" then
		local titles = EndgameData.Titles(player)
		if titles and type(reward.Text) == "string" then
			titles[reward.Text] = true
		end
	end
	return Seasons.RewardText(reward)
end

-- A clear of `tier` in time during the current season: its best, and every milestone reached (once each).
local function seasonClear(player: Player, tier: number, seconds: number): { string }
	local season = Seasons.Current()
	local granted = {}
	if not season then
		return granted
	end
	local s = EndgameData.Season(player, season.Id)
	if not s then
		return granted
	end
	if tier > s.Best or (tier == s.Best and (s.BestTime == 0 or seconds < s.BestTime)) then
		s.Best, s.BestTime = tier, math.floor(seconds)
	end
	for _, m in season.Milestones do
		local key = tostring(m.Tier)
		if tier >= m.Tier and not s.Claimed[key] then
			s.Claimed[key] = true
			table.insert(granted, grantSeasonReward(player, m.Reward))
		end
	end
	return granted
end

----------------------------------------------------------------------------------------------------
-- Rifts
----------------------------------------------------------------------------------------------------

type Entry = {
	Player: Player,
	PrevChampion: any,
	LeftWorld: boolean,
	Loot: { any },
	Gold: number,
	Xp: number,
	Settled: boolean,
	Class: string?,
	Result: any?,
}
type Rift = {
	RunId: number?,
	Tier: number,
	Level: number,
	RealmId: string,
	HealthPower: number,
	DamagePower: number,
	PartySize: number,
	Entries: { [Player]: Entry },
	StartedAt: number?, -- os.clock()
	EndsAt: number?, -- server time
	Progress: number,
	Goal: number,
	Guardian: Model?,
	GuardianName: string?,
	Completed: boolean,
	Failed: boolean,
	LateWarned: boolean,
	ReturnPosition: Vector3?,
	ReturnFacing: Vector3,
}

local riftOf: { [Player]: Rift } = {}
local riftByRun: { [number]: Rift } = {}
local starting: { [Player]: boolean } = {}

function RiftService.IsInRift(player: Player): boolean
	return riftOf[player] ~= nil
end

local function setAttributes(rift: Rift)
	for player in rift.Entries do
		if player.Parent == Players and riftOf[player] == rift then
			player:SetAttribute("RiftTier", rift.Tier)
			player:SetAttribute("RiftEndsAt", rift.EndsAt)
			player:SetAttribute("RiftStartedAt", if rift.EndsAt then rift.EndsAt - Rifts.TimeLimit else nil)
			player:SetAttribute("RiftProgress", math.clamp(rift.Progress / math.max(rift.Goal, 1), 0, 1))
			player:SetAttribute("RiftGuardian", if rift.Guardian ~= nil or rift.Completed then true else nil)
			player:SetAttribute("RiftDone", if rift.Completed then true else nil)
		end
	end
end

local function clearAttributes(player: Player)
	for _, name in { "RiftTier", "RiftEndsAt", "RiftStartedAt", "RiftProgress", "RiftGuardian", "RiftDone" } do
		player:SetAttribute(name, nil)
	end
end

local function forget(player: Player)
	local rift = riftOf[player]
	riftOf[player] = nil
	starting[player] = nil
	clearAttributes(player)
	if rift then
		rift.Entries[player] = nil
		if next(rift.Entries) == nil and rift.RunId then
			riftByRun[rift.RunId] = nil
		end
	end
end

local function members(rift: Rift): { Player }
	local list = {}
	for player in rift.Entries do
		if player.Parent == Players and (rift.RunId == nil or player:GetAttribute("TrialRunId") == rift.RunId) then
			table.insert(list, player)
		end
	end
	return list
end

local function settle(rift: Rift, entry: Entry, obols: number)
	if entry.Settled then
		return
	end
	entry.Settled = true
	local gold = math.floor(math.max(obols, 0) * OBOL_GOLD * Leveling.Power(rift.Level) + 0.5)
	if gold > 0 then
		local ok, added = call(getInventory(), "AddGold", entry.Player, gold)
		if ok and added == true then
			entry.Gold += gold
		end
	end
end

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

-- Crafting materials: the Forge's shards (CraftService.AddShards: Dust / Shard / Ember) when it exists, else any
-- profession service's material grant (guarded; parallel builders).
local function grantMaterials(player: Player, count: number): number
	local craft = getCraft()
	if craft and type(craft.AddShards) == "function" then
		local shards = { Dust = count, Shard = math.ceil(count / 2), Ember = math.floor(count / 4) }
		local ok, added = pcall(craft.AddShards, player, shards)
		if ok and added ~= false then
			return count
		end
	end
	local folder = Services:FindFirstChild("Online")
	for _, name in { "ProfessionService", "CraftingService" } do
		local module = folder and folder:FindFirstChild(name)
		if module and module:IsA("ModuleScript") then
			local ok, service = pcall(require, module)
			if ok and type(service) == "table" then
				for _, fn in { "GrantEndgameMaterials", "AddMaterial", "GiveMaterial", "GrantMaterial" } do
					if type(service[fn]) == "function" then
						if pcall(service[fn], player, "rift_shard", count) then
							return count
						end
					end
				end
			end
		end
	end
	return 0
end

-- One player's clear: rewards, unlocks, best, ladders, season. Returns the RiftResult payload.
local function reward(rift: Rift, entry: Entry, seconds: number, inTime: boolean, at: Vector3?): any
	local player = entry.Player
	local level = heroLevel(player)
	local r = Rifts.Rewards(rift.Tier, inTime)
	-- XP: a share of the hero's level bar (at the cap, of the last level's: Paragon XP through ProgressionService)
	local xp = math.floor(Leveling.XpToNext(math.min(level, Leveling.MaxLevel - 1)) * r.XpFraction)
	local okXp, addedXp = call(getProgression(), "AddXp", player, xp, at)
	if okXp and type(addedXp) == "number" then
		entry.Xp += addedXp
	end
	local gold = math.floor(r.Gold * Leveling.Power(rift.Level))
	local okGold, goldAdded = call(getInventory(), "AddGold", player, gold)
	if okGold and goldAdded == true then
		entry.Gold += gold
	end
	local items = 0
	local okStats, stats = call(getGear(), "GetStats", player)
	local magicFind = if okStats and type(stats) == "table" then (stats.MagicFind or 0) else 0
	for i = 1, r.Items do
		local ok, item = call(getItems(), "RollDrop", rift.Level, {
			MinRarity = if i == 1 then r.MinRarity else nil,
			Boss = true,
			Elite = true,
			MagicFind = magicFind + 0.02 * rift.Tier,
			ChampionId = heroChampion(player),
		})
		if ok and type(item) == "table" and at then
			local angle = i * 2.4
			call(getLoot(), "Drop", player, "Item", item, at + Vector3.new(math.cos(angle) * 4, 0, math.sin(angle) * 4))
			items += 1
		end
	end
	-- a set piece chance (CraftService.RollSetDrop's Rift odds), in time only
	local craft = getCraft()
	if inTime and at and craft and type(craft.RollSetDrop) == "function" then
		local okSet, piece = pcall(craft.RollSetDrop, player, rift.Level, { Rift = true, Boss = true })
		if okSet and type(piece) == "table" then
			call(getLoot(), "Drop", player, "Item", piece, at + Vector3.new(0, 0, -4))
			items += 1
		end
	end
	call(getLoadout(), "AddEssence", player, r.Essence)
	local materials = grantMaterials(player, r.Materials)

	local data = EndgameData.Rift(player)
	local unlocked, newBest = nil, false
	local seasonRewards = {}
	if data then
		data.Clears += 1
		if inTime then
			data.Max = math.max(data.Max, math.min(rift.Tier + Rifts.Unlocks(seconds), Rifts.MaxTier))
			if rift.Tier > data.Best or (rift.Tier == data.Best and (data.BestTime == 0 or seconds < data.BestTime)) then
				data.Best, data.BestTime, data.Class = rift.Tier, math.floor(seconds), entry.Class
				newBest = true
			end
			RiftService.Submit(player, rift.Tier, seconds, entry.Class)
			seasonRewards = seasonClear(player, rift.Tier, seconds)
		end
		unlocked = data.Max
		EndgameData.Dirty(player, true)
	end
	local achievements = getAchievements()
	if achievements then
		call(achievements, "Progress", player, "RiftClears", 1)
	end
	return {
		Tier = rift.Tier,
		Time = math.floor(seconds),
		InTime = inTime,
		Max = unlocked,
		Gold = gold,
		Xp = if okXp and type(addedXp) == "number" then addedXp else 0,
		Items = items,
		Essence = r.Essence,
		Materials = materials,
		NewBest = newBest,
		SeasonRewards = seasonRewards,
	}
end

local function complete(rift: Rift, how: string, at: Vector3?, forcedSeconds: number?)
	if rift.Completed or rift.Failed then
		return
	end
	rift.Completed = true
	rift.Progress = math.max(rift.Progress, rift.Goal)
	local seconds = forcedSeconds or (if rift.StartedAt then os.clock() - rift.StartedAt else 0)
	local inTime = seconds <= Rifts.TimeLimit
	setAttributes(rift)
	if not at then
		for _, player in members(rift) do
			local root = rootOf(player)
			if root then
				at = root.Position - Vector3.new(0, root.Size.Y / 2 + 2, 0)
				break
			end
		end
	end
	for _, player in members(rift) do
		local entry = rift.Entries[player]
		if entry and not entry.Result then
			local ok, result = pcall(reward, rift, entry, seconds, inTime, at)
			if not ok then
				warn(`[RiftService] rift rewards for {player.Name} failed: {result}`)
				result = { Tier = rift.Tier, Time = math.floor(seconds), InTime = inTime }
			end
			entry.Result = result
			OnlineNet.Fire(player, "RiftResult", result)
			toast(player, if inTime
				then `◆ Rift {rift.Tier} cleared in {Rifts.FormatTime(seconds)}!`
				else `Rift {rift.Tier} cleared, but the obelisk's light had run out ({Rifts.FormatTime(seconds)}).`, "Level")
		end
	end
	if how == "Guardian" and rift.RunId then
		-- let the spoils land, then the results screen
		local runId = rift.RunId
		task.delay(2.5, function()
			call(getTrials(), "EndOnlineRun", runId, true)
		end)
	end
end

local function pickGuardian(): (string?, string?)
	local pool = {}
	for _, id in Rifts.GuardianPool do
		local def = MobsData and MobsData.Defs and MobsData.Defs[id]
		if def then
			table.insert(pool, id)
		end
	end
	if #pool == 0 then
		return nil, nil
	end
	local id = pool[math.random(1, #pool)]
	local name = MobsData.Defs[id].Name or id
	local okRoster, roster = pcall(require, ReplicatedStorage.Shared.Online.BossRoster)
	local entry = okRoster and type(roster) == "table" and roster.Bosses and roster.Bosses[id]
	if entry and type(entry.Name) == "string" then
		name = entry.Name
	end
	return id, name
end

local function spawnGuardian(rift: Rift)
	if rift.Guardian or rift.Completed or not rift.RunId then
		return
	end
	local anchor: Player? = nil
	for _, player in members(rift) do
		if alive(player) and rootOf(player) then
			anchor = player
			break
		end
	end
	local mobs = getMobs()
	local id, name = pickGuardian()
	local root = anchor and rootOf(anchor)
	local okRegion, region = call(getTrials(), "RegionOf", anchor)
	if not anchor or not root or not mobs or not id or not (okRegion and region) then
		-- nothing to summon it with: the rift is cleared rather than trapping the party
		complete(rift, "Guardian", nil, nil)
		return
	end
	local facing = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	facing = if facing.Magnitude > 0.01 then facing.Unit else Vector3.zAxis
	local position = root.Position + facing * 14
	local party = 1 + 0.6 * math.max(rift.PartySize - 1, 0)
	local ok, model = pcall(mobs.Spawn, id, position, {
		Region = region,
		RunId = rift.RunId,
		Level = rift.Level,
		OnlineRun = true,
		Boss = true,
		HealthMult = rift.HealthPower * Rifts.GuardianHealth * party,
		DamageMult = rift.DamagePower * Rifts.GuardianDamage,
	})
	if not ok or typeof(model) ~= "Instance" then
		warnOnce("guardian" .. tostring(id), `the Rift Guardian {id} failed to spawn: {model}`)
		complete(rift, "Guardian", nil, nil)
		return
	end
	model:SetAttribute("RiftGuardian", true)
	model:SetAttribute("BossName", `{name}, Rift Guardian`)
	rift.Guardian = model
	rift.GuardianName = name
	setAttributes(rift)
	for _, player in members(rift) do
		OnlineNet.Fire(player, "RiftGuardian", { Name = name })
		toast(player, `◆ The Rift Guardian {name} tears through!`, "Warn")
	end
end

local function addProgress(rift: Rift, amount: number)
	if rift.Completed or amount <= 0 then
		return
	end
	rift.Progress = math.min(rift.Progress + amount, rift.Goal)
	if rift.Progress >= rift.Goal and not rift.Guardian then
		task.spawn(spawnGuardian, rift)
	end
	setAttributes(rift)
end

local function onMobDied(model: Model, _killer: Model?, mobId: string?, runId: any)
	if typeof(model) ~= "Instance" or typeof(runId) ~= "number" then
		return
	end
	local rift = riftByRun[runId]
	if not rift then
		return
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	local center = if root and root:IsA("BasePart") then root.Position - Vector3.new(0, root.Size.Y / 2, 0) else nil
	local summoned = model:GetAttribute("MobSummoned") == true
	local elite = model:GetAttribute("Elite")
	local isElite = elite ~= nil and elite ~= false and elite ~= ""
	local boss = model:GetAttribute("Boss") == true
	local cost = Leveling.MobCost(if type(mobId) == "string" then mobId else model:GetAttribute("MobId"))
	-- XP for everyone still in the rift (as DungeonGateService)
	local mobLevel = model:GetAttribute("MobLevel")
	local opts = { Elite = isElite, Boss = boss, Summoned = summoned }
	for _, player in members(rift) do
		local entry = rift.Entries[player]
		local okXp, xp = pcall(Leveling.MobXp, cost, if type(mobLevel) == "number" then mobLevel else rift.Level, heroLevel(player), opts)
		if entry and okXp and type(xp) == "number" and xp > 0 then
			local okAdd, added = call(getProgression(), "AddXp", player, xp, center)
			if okAdd and type(added) == "number" then
				entry.Xp += added
			end
		end
	end
	if rift.Completed then
		return
	end
	if model == rift.Guardian then
		complete(rift, "Guardian", center, nil)
		return
	end
	if boss and not summoned then
		-- the dungeon's warden: it counts as the guardian (the run is ending in victory anyway)
		complete(rift, "Warden", center, nil)
		return
	end
	if summoned then
		return
	end
	addProgress(rift, cost * Rifts.ProgressPerCost * (if isElite then Rifts.EliteMult else 1))
end

-- LootService.DropListeners: what dropped for a rift player (the results screen)
local function onDrop(player: Player, view: any)
	local rift = riftOf[player]
	local entry = rift and rift.Entries[player]
	if not entry or player:GetAttribute("InOnlineRun") ~= true or type(view) ~= "table" then
		return
	end
	if view.Kind == "Item" and type(view.Item) == "table" then
		table.insert(entry.Loot, view.Item)
	elseif view.Kind == "Gold" and type(view.Amount) == "number" then
		entry.Gold += view.Amount
	end
end

local function hooks(rift: Rift)
	local h = {}

	function h.Enter(player: Player)
		local entry = rift.Entries[player]
		if not entry then
			return
		end
		call(getWorld(), "LeaveWorld", player, false)
		entry.LeftWorld = true
		entry.PrevChampion = player:GetAttribute("ChampionId")
	end

	function h.Character(player: Player, character: Model)
		call(getLoadout(), "Apply", player, character)
	end

	function h.Finish(_run: any, victory: boolean, runMembers: { any })
		if victory and not rift.Completed then
			complete(rift, "Warden", nil, nil)
		elseif not victory and not rift.Completed then
			rift.Failed = true
			for _, player in members(rift) do
				OnlineNet.Fire(player, "RiftResult", { Tier = rift.Tier, Failed = true })
			end
		end
		local lootBy, goldBy, xpBy = {}, {}, {}
		for _, member in runMembers do
			local player = member.Player
			local entry = player and rift.Entries[player]
			if entry then
				settle(rift, entry, tonumber(member.Obols) or 0)
				local key = tostring(player.UserId)
				lootBy[key] = lootShown(entry)
				goldBy[key] = entry.Gold
				xpBy[key] = entry.Xp
			end
		end
		local seconds = if rift.StartedAt then os.clock() - rift.StartedAt else 0
		return {
			Loot = lootBy,
			Gold = goldBy,
			Xp = xpBy,
			ReturnTo = "the Rift Obelisk",
			RiftTier = rift.Tier,
			RiftTime = math.floor(seconds),
			RiftCleared = rift.Completed,
			RiftInTime = rift.Completed and seconds <= Rifts.TimeLimit,
		}
	end

	function h.Exit(player: Player, member: any, _run: any): boolean
		local entry = rift.Entries[player]
		if not entry then
			return false
		end
		settle(rift, entry, tonumber(member and member.Obols) or 0)
		local world = getWorld()
		local handled = true
		if entry.LeftWorld then
			call(getLoot(), "CollectAll", player)
			if entry.PrevChampion ~= nil then
				player:SetAttribute("ChampionId", entry.PrevChampion)
			end
			local position, facing = returnPoint()
			position = position or rift.ReturnPosition
			local back = false
			if position then
				local ok, result = call(world, "ReturnToWorld", player, Rifts.ObeliskZone, position, facing)
				back = ok and result == true
			end
			if not back then
				call(world, "EnterWorld", player)
				local okIn, isIn = call(world, "IsInWorld", player)
				handled = okIn and isIn == true
			end
		else
			unprotect(player)
		end
		forget(player)
		return handled
	end

	return h
end

local function gatherParty(player: Player, center: Vector3?): { Player }
	local list = { player }
	local others = {}
	for _, other in Players:GetPlayers() do
		if other ~= player and sameParty(player, other) and other:GetAttribute("InWorld") == true and alive(other) and not inAnyRun(other) and not riftOf[other] then
			local root = rootOf(other)
			local d = if root and center then Vector3.new(root.Position.X - center.X, 0, root.Position.Z - center.Z).Magnitude else math.huge
			if d <= Rifts.PartyRadius then
				table.insert(others, { Player = other, Distance = d })
			end
		end
	end
	table.sort(others, function(a, b)
		return a.Distance < b.Distance
	end)
	for _, e in others do
		if #list >= MAX_PARTY then
			break
		end
		table.insert(list, e.Player)
	end
	return list
end

local function pickRealm(): string
	local list = {}
	for _, id in Rifts.Realms do
		if Realms and Realms.Realms and Realms.Realms[id] then
			table.insert(list, id)
		end
	end
	return if #list > 0 then list[math.random(1, #list)] else ((Realms and Realms.DefaultRealm) or "Necropolis")
end

local function startRift(player: Player, tierArg: any, debug: boolean?): (boolean, string?)
	if starting[player] or riftOf[player] or inAnyRun(player) then
		return false, "You are already in a run."
	end
	if player:GetAttribute("InWorld") ~= true or not alive(player) then
		return false, "Enter the world first."
	end
	local data = EndgameData.Rift(player)
	if not data then
		return false, "Your hero is still loading."
	end
	local tier = Rifts.ClampTier(tierArg)
	if not debug then
		if heroLevel(player) < Rifts.MinLevel then
			return false, `Rifts open at level {Rifts.MinLevel}.`
		end
		if tier > data.Max then
			return false, `Rift {tier} is sealed: clear Rift {data.Max} in time first.`
		end
		if not nearObelisk(player, Rifts.UseRange + 4) then
			return false, "Stand at the Rift Obelisk."
		end
	end
	local trials = getTrials()
	if not trials or type(trials.StartOnlineRun) ~= "function" then
		return false, "The obelisk is dark (rifts are unavailable)."
	end
	local feet = obeliskFeet()
	local root = rootOf(player)
	local party = gatherParty(player, if debug and root then root.Position else feet)
	local total = 0
	for _, p in party do
		total += heroLevel(p)
	end
	local level = math.clamp(math.floor(total / #party + 0.5), 1, Leveling.MaxLevel)
	local power = mobPower(level)
	local position, facing = returnPoint()
	local realmId = pickRealm()
	local rift: Rift = {
		RunId = nil,
		Tier = tier,
		Level = level,
		RealmId = realmId,
		HealthPower = power * Rifts.HealthScale(tier),
		DamagePower = power * Rifts.DamageScale(tier),
		PartySize = #party,
		Entries = {},
		StartedAt = nil,
		EndsAt = nil,
		Progress = 0,
		Goal = Rifts.Goal(#party),
		Guardian = nil,
		GuardianName = nil,
		Completed = false,
		Failed = false,
		LateWarned = false,
		ReturnPosition = position,
		ReturnFacing = facing,
	}
	local champions = {}
	for _, p in party do
		starting[p] = true
		riftOf[p] = rift
		rift.Entries[p] = { Player = p, PrevChampion = nil, LeftWorld = false, Loot = {}, Gold = 0, Xp = 0, Settled = false, Class = heroClass(p), Result = nil }
		champions[p] = heroChampion(p)
		protect(p, ENTRY_PROTECTION)
		OnlineNet.Fire(p, "RiftEntering", { Tier = tier, Realm = realmId })
		if p ~= player then
			toast(p, `{player.DisplayName} opened Rift {tier}: your party goes in.`, "Info")
		end
	end
	local opts = hooks(rift) :: any
	opts.Level = level
	opts.MobPower = power
	opts.MobHealthPower = rift.HealthPower
	opts.MobDamagePower = rift.DamagePower
	opts.Champions = champions
	opts.Rift = tier
	opts.ReturnTo = { ZoneId = Rifts.ObeliskZone, GateId = "RiftObelisk", Position = position, Facing = facing }
	local ok, result, reason, runId = pcall(trials.StartOnlineRun, party, realmId, opts)
	for _, p in party do
		starting[p] = nil
	end
	if ok and result == true and typeof(runId) == "number" then
		rift.RunId = runId
		riftByRun[runId] = rift
		rift.StartedAt = os.clock()
		rift.EndsAt = serverNow() + Rifts.TimeLimit
		setAttributes(rift)
		for _, p in members(rift) do
			OnlineNet.Fire(p, "RiftStarted", { Tier = tier, EndsAt = rift.EndsAt, Goal = rift.Goal })
		end
		return true, nil
	end
	if not ok then
		warn(`[RiftService] StartOnlineRun failed: {result}`)
	end
	for _, p in party do
		local entry = rift.Entries[p]
		if riftOf[p] == rift and entry and not entry.LeftWorld then
			forget(p)
			unprotect(p)
		end
	end
	return false, if ok and type(reason) == "string" then reason else "The rift would not open."
end

local function riftInfo(player: Player)
	local data = EndgameData.Rift(player)
	local feet = obeliskFeet()
	local party = {}
	for _, p in gatherParty(player, feet) do
		table.insert(party, { Name = p.DisplayName, Level = heroLevel(p), Class = heroClass(p) })
	end
	local nextSeason = Seasons.Next()
	OnlineNet.Fire(player, "RiftInfo", {
		Max = if data then data.Max else 1,
		Best = if data then data.Best else 0,
		BestTime = if data then data.BestTime else 0,
		Clears = if data then data.Clears else 0,
		Level = heroLevel(player),
		MinLevel = Rifts.MinLevel,
		MaxTier = Rifts.MaxTier,
		TimeLimit = Rifts.TimeLimit,
		Near = nearObelisk(player, Rifts.UseRange + 4),
		InRift = riftOf[player] ~= nil,
		Class = heroClass(player),
		Party = party,
		Season = seasonView(player),
		NextSeason = if nextSeason then { Id = nextSeason.Id, Name = nextSeason.Name, Starts = nextSeason.Starts } else nil,
		Titles = (function()
			local list = {}
			for title in EndgameData.Titles(player) or {} do
				table.insert(list, title)
			end
			return list
		end)(),
	})
end

local function onStart(player: Player, tier: any)
	if not OnlineNet.IsInt(tier, 1, Rifts.MaxTier) then
		return
	end
	local ok, reason = startRift(player, tier, false)
	if not ok and reason then
		toast(player, reason, "Warn")
	end
end

local function timerTick()
	for runId, rift in riftByRun do
		if rift.Completed or rift.Failed or not rift.StartedAt then
			continue
		end
		local elapsed = os.clock() - rift.StartedAt
		if elapsed > Rifts.TimeLimit and not rift.LateWarned then
			rift.LateWarned = true
			for _, player in members(rift) do
				toast(player, "The obelisk's light runs out: finish the rift for lesser spoils (no new tier).", "Warn")
			end
		end
		if elapsed > Rifts.TimeLimit * 2 then
			rift.Failed = true
			for _, player in members(rift) do
				OnlineNet.Fire(player, "RiftResult", { Tier = rift.Tier, Failed = true })
				toast(player, "The rift collapses.", "Warn")
			end
			call(getTrials(), "EndOnlineRun", runId, false)
		end
	end
end

local function findPlayer(name: any): Player?
	if type(name) == "string" and name ~= "" then
		local p = Players:FindFirstChild(name)
		return if p and p:IsA("Player") then p else nil
	end
	return Players:GetPlayers()[1]
end

local started = false
function RiftService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()

	OnlineNet.On("RiftInfo", riftInfo)
	OnlineNet.On("RiftStart", onStart)
	OnlineNet.On("RiftLeaderboard", onLeaderboard)

	task.defer(function()
		local mobs = getMobs()
		if mobs and type(mobs.Died) == "table" and type(mobs.Died.Connect) == "function" then
			mobs.Died:Connect(function(...)
				local ok, err = pcall(onMobDied, ...)
				if not ok then
					warnOnce("died" .. tostring(err), `kill handling failed: {err}`)
				end
			end)
		else
			warnOnce("mobs", "MobService.Died unavailable: rifts can't progress")
		end
		local loot = getLoot()
		if loot and type(loot.DropListeners) == "table" then
			table.insert(loot.DropListeners, onDrop)
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		forget(player)
		lastAsk[player] = nil
	end)

	local acc, buildAcc = 0, 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		buildAcc += dt
		if acc >= 0.5 then
			acc = 0
			local ok, err = pcall(timerTick)
			if not ok then
				warnOnce("tick" .. tostring(err), `timer failed: {err}`)
			end
		end
		if buildAcc >= 3 then
			buildAcc = 0
			local ok, err = pcall(buildObelisk)
			if not ok then
				warnOnce("obelisk" .. tostring(err), `obelisk build failed: {err}`)
			end
		end
	end)

	local training = getTraining()
	if training and type(training.RegisterDebugCommand) == "function" then
		-- RiftStart(tier?, playerName?): open a rift wherever the player stands (no level / unlock / obelisk checks)
		training.RegisterDebugCommand("RiftStart", function(a: any, b: any)
			local tier, name = a, b
			if tonumber(a) == nil and a ~= nil then
				tier, name = b, a -- RiftStart("PlayerName", tier) works too
			end
			local target = findPlayer(name)
			if not target then
				return "no player"
			end
			local okStart, reason = startRift(target, tonumber(tier) or 1, true)
			return if okStart then `Rift {Rifts.ClampTier(tonumber(tier) or 1)} opened for {target.Name}` else `refused: {reason}`
		end)
		-- RiftComplete(playerName?, seconds?): clear the player's rift now (in time unless `seconds` > the limit)
		training.RegisterDebugCommand("RiftComplete", function(name: any, seconds: any)
			local target = findPlayer(name)
			local rift = target and riftOf[target]
			if not rift then
				return "not in a rift"
			end
			complete(rift, "Guardian", nil, tonumber(seconds) or (if rift.StartedAt then os.clock() - rift.StartedAt else 1))
			return `Rift {rift.Tier} completed`
		end)
		-- SetSeason(seasonId | "clear"): force the current season (Shared/Online/Seasons.OverrideId) on this server
		training.RegisterDebugCommand("SetSeason", function(id: any)
			if id == nil or id == "clear" or id == "" then
				(Seasons :: any).OverrideId = nil
			elseif Seasons.Get(tostring(id)) then
				(Seasons :: any).OverrideId = tostring(id)
			else
				return `unknown season {id}`
			end
			local current = Seasons.Current()
			return if current then `season {current.Id}: {current.Name}` else "no season"
		end)
	end
end

return RiftService
