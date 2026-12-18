-- Pantheon Online secrets (roblox/ONLINE.md "A living, interactive world", part 1): hidden chests, walled and
-- buried caches, puzzle shrines, lore tablets and cursed chests in every zone. Data: Shared/Online/Secrets (placement
-- per zone near the region landmarks, deterministic). Client: Controllers/Online/SecretsUi.
--
-- Building: once a zone is built (WorldService), every secret of it is raised as anchored parts in
-- Workspace.World.<ZoneId>.Secrets.<secretId> at its spot (Secrets.LocalSpot, nudged out of the collision by
-- InteractablesService.FreeSpot). Walls and urns are InteractablesService breakables (attack them).
-- Interaction: the usable parts carry the tag "WorldEventObject" with EventUid = "Secret", ObjectId = "<secretId>" or
-- "<secretId>:<part>" (b1..b3 braziers, t1..t3 statues), Verb, Usable, Range, plus SecretId and SecretClaim (true on
-- the per-hero claimables: chests and tablets). WorldEventUi already draws the F prompt and sends
-- OnlineAction EventInteract(uid, objectId); WorldEventService ignores the uid "Secret", this service answers it.
-- Found state is per hero (Hero.Secrets = { [secretId] = true }); shared world state (a broken wall, a lit brazier, a
-- cursed chest's waves) is the same for everyone, and every hero who hasn't claimed a secret yet can claim it.
--   Chest / Wall / Urns   F on the chest pays (Secrets.Config.Rewards[kind]); Wall / Urns only once the wall or the
--                         marked urn is broken
--   Shrine                Braziers: F lights a brazier; the right order (their pips) solves it, a wrong one puts them
--                         all out. Plates: step on all four within PlateWindow s. Statues: F turns a statue 90 degrees;
--                         all facing the dial solves it. A solve pays every hero within PuzzleRewardRange who hasn't
--                         claimed it (a reward chest bursts open); the shrine resets PuzzleReset s later.
--   Lore                  F reads it (OnlineEvent "SecretLore" opens the reader); the first read pays a little
--   Cursed                F breaks the seal: CursedWaves waves of the region's mobs; kill them all within CursedTime and
--                         every hero within CursedRange is paid (claimers in full, others a token of gold)
-- Tally (AchievementService.Progress): SecretsFound, PuzzlesSolved, LorePages, CursedChests.
--
-- OnlineEvent fired: "Secrets" { Found = { secretId } } (GetState and every change), "SecretFound" { Id, Kind, Name,
--   ZoneId, Gold, Xp, Items, Essence }, "SecretLore" { Id }, "SecretsReveal" { ZoneId, List = { { Id, Kind, Name,
--   Position, Found } } } (debug).
-- OnlineAction handled: EventInteract("Secret", objectId), GetState.
-- API: SecretsService.Start(), SecretsService.Found(player) -> { [id] = true }, SecretsService.Position(id) -> Vector3?
-- Debug (ServerStorage.DebugCommand, Studio): RevealSecrets(playerName?), SecretsState(zoneId?),
--   SecretsReset(playerName?) (forgets the hero's found secrets), SecretSolve(secretId) (solves a shrine / clears a
--   cursed chest's waves).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Online = ReplicatedStorage.Shared.Online
local Secrets = require(Online.Secrets)
local Regions = require(Online.Regions)
local Leveling = require(Online.Leveling)
local OnlineNet = require(script.Parent.OnlineNet)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)

local getWorld = OnlineNet.Lazy("Online/WorldService")
local getProfiles = OnlineNet.Lazy("Online/ProfileService")
local getInteractables = OnlineNet.Lazy("Online/InteractablesService")
local getMobs = OnlineNet.Lazy("Trials/MobService")
local getLoot = OnlineNet.Lazy("Online/LootService")
local getItems = OnlineNet.Lazy("Online/ItemService")
local getInventory = OnlineNet.Lazy("Online/InventoryService")
local getProgression = OnlineNet.Lazy("Online/ProgressionService")
local getLoadout = OnlineNet.Lazy("Online/LoadoutService")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getTraining = OnlineNet.Lazy("TrainingService")

local SecretsService = {}

local OBJECT_TAG = "WorldEventObject"
local UID = "Secret"
local INTERACT_COOLDOWN = 0.35
local Config = Secrets.Config
local GOLD = Color3.fromRGB(240, 196, 92)
local CURSE = Color3.fromRGB(170, 70, 255)
local FLAME = Color3.fromRGB(255, 160, 60)
local DIRS = { Vector3.new(0, 0, -1), Vector3.new(1, 0, 0), Vector3.new(0, 0, 1), Vector3.new(-1, 0, 0) }

local rng = Random.new()
local started = false
local states: { [string]: any } = {}
local builtZones: { [string]: boolean } = {}
local lastUse: { [Player]: number } = {}
local cursedMobs: { [Model]: any } = {}

local MobsData: any = nil
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Trials.Mobs)
	MobsData = if ok then result else nil
end

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(`[SecretsService] {message}`)
	end
end

local function call(module: any, name: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil
	end
	return pcall(module[name], ...)
end

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function zoneRecord(zoneId: string): any?
	local ok, zone = call(getWorld(), "GetZone", zoneId)
	return if ok and type(zone) == "table" and zone.Built then zone else nil
end

local function zoneOf(player: Player): string?
	local ok, zoneId = call(getWorld(), "ZoneOf", player)
	return if ok and type(zoneId) == "string" then zoneId else nil
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	if not character or not CombatService.IsAlive(character) then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function heroesNear(zoneId: string, position: Vector3, range: number): { Player }
	local list = {}
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("InWorld") == true and zoneOf(player) == zoneId then
			local root = rootOf(player)
			if root and flat(root.Position - position).Magnitude <= range then
				table.insert(list, player)
			end
		end
	end
	return list
end

local function toast(player: Player, text: string, kind: string?)
	OnlineNet.Toast(player, text, kind)
end

local function hero(player: Player): any?
	local ok, h = call(getProfiles(), "Active", player)
	return if ok and type(h) == "table" then h else nil
end

local function foundOf(player: Player): { [string]: boolean }?
	local h = hero(player)
	if not h then
		return nil
	end
	if type(h.Secrets) ~= "table" then
		h.Secrets = {}
	end
	return h.Secrets
end

function SecretsService.Found(player: Player): { [string]: boolean }
	return foundOf(player) or {}
end

local function hasFound(player: Player, id: string): boolean
	local found = foundOf(player)
	return found ~= nil and found[id] == true
end

local function sendFound(player: Player)
	local found = foundOf(player)
	local list = {}
	for id, on in found or {} do
		if on == true and Secrets.Get(id) then
			table.insert(list, id)
		end
	end
	table.sort(list)
	OnlineNet.Fire(player, "Secrets", { Found = list })
end

----------------------------------------------------------------------------------------------------
-- Parts
----------------------------------------------------------------------------------------------------

local function part(props: { [string]: any }, parent: Instance?): BasePart
	local p = Instance.new(props.ClassName or "Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CastShadow = props.CastShadow == true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		if k ~= "ClassName" and k ~= "CastShadow" then
			(p :: any)[k] = v
		end
	end
	p.Parent = parent
	return p :: BasePart
end

local function light(parent: Instance, color: Color3, range: number, brightness: number): PointLight
	local l = Instance.new("PointLight")
	l.Color = color
	l.Range = range
	l.Brightness = brightness
	l.Shadows = false
	l.Parent = parent
	return l
end

local function sparkle(parent: Instance, color: Color3, rate: number, size: number?): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Color = ColorSequence.new(color)
	e.LightEmission = 1
	e.Rate = rate
	e.Lifetime = NumberRange.new(0.8, 1.6)
	e.Speed = NumberRange.new(0.4, 1.4)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, size or 0.3), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	e.Parent = parent
	return e
end

local function label(parent: BasePart, text: string, color: Color3, height: number, maxDistance: number?): BillboardGui
	local gui = Instance.new("BillboardGui")
	gui.Name = "SecretLabel"
	gui.Size = UDim2.fromOffset(260, 26)
	gui.StudsOffsetWorldSpace = Vector3.new(0, height, 0)
	gui.MaxDistance = maxDistance or 55
	gui.LightInfluence = 0
	gui.Adornee = parent
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Size = UDim2.fromScale(1, 1)
	t.Font = Enum.Font.GothamBlack
	t.TextSize = 15
	t.TextColor3 = color
	t.TextStrokeTransparency = 0.2
	t.Text = text
	t.Parent = gui
	gui.Parent = parent
	return gui
end

-- A usable part: the WorldEventUi F prompt picks it up.
local function usable(p: BasePart, secretId: string, objectId: string, verb: string, on: boolean, claim: boolean?, range: number?)
	p:SetAttribute("EventUid", UID)
	p:SetAttribute("ObjectId", objectId)
	p:SetAttribute("Verb", verb)
	p:SetAttribute("Usable", on)
	p:SetAttribute("Range", range or Config.ClaimRange)
	p:SetAttribute("SecretId", secretId)
	p:SetAttribute("SecretClaim", claim == true)
	CollectionService:AddTag(p, OBJECT_TAG)
end

local function burst(at: Vector3, color: Color3, size: number?)
	local holder = part({ Size = Vector3.one, Transparency = 1, CFrame = CFrame.new(at) }, workspace:FindFirstChild("OnlineFx") or workspace)
	local e = sparkle(holder, color, 0, 0.6)
	e.Speed = NumberRange.new(6, 14)
	e:Emit(math.floor(30 * (size or 1)))
	local flash = part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 1.5, Material = Enum.Material.Neon, Color = color, Transparency = 0.2, CFrame = CFrame.new(at) }, holder)
	light(flash, color, 18, 3)
	TweenService:Create(flash, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = Vector3.one * 9 * (size or 1), Transparency = 1 }):Play()
	Debris:AddItem(holder, 2)
end

-- A chest; returns { Model, Body, Lid }.
local function buildChest(parent: Instance, cf: CFrame, cursed: boolean?): any
	local m = Instance.new("Model")
	m.Name = "Chest"
	local wood = if cursed then Color3.fromRGB(40, 28, 46) else Color3.fromRGB(112, 70, 40)
	local trim = if cursed then CURSE else GOLD
	local body = part({ Name = "Body", Size = Vector3.new(3.2, 1.8, 2.1), Color = wood, Material = Enum.Material.Wood, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 0.9, 0) }, m)
	local lid = part({ Name = "Lid", Size = Vector3.new(3.3, 0.8, 2.2), Color = wood, Material = Enum.Material.Wood, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 2.2, 0) }, m)
	for _, x in { -1.2, 1.2 } do
		part({ Size = Vector3.new(0.25, 2.7, 2.25), Color = trim, Material = Enum.Material.Metal, CanQuery = true, CFrame = cf * CFrame.new(x, 1.35, 0) }, m)
	end
	local lock = part({ Name = "Lock", Size = Vector3.new(0.6, 0.7, 0.2), Color = trim, Material = Enum.Material.Neon, CanQuery = true, CFrame = cf * CFrame.new(0, 1.6, -1.15) }, m)
	sparkle(lock, trim, if cursed then 4 else 1.5, 0.3)
	light(lock, trim, if cursed then 12 else 7, if cursed then 1.5 else 0.7)
	if cursed then
		for i = -1, 1, 2 do
			part({ Size = Vector3.new(0.25, 0.25, 4.2), Color = Color3.fromRGB(90, 80, 100), Material = Enum.Material.Metal, CanQuery = true, CFrame = cf * CFrame.new(0, 1.3, 0) * CFrame.Angles(0, math.rad(45 * i), 0) }, m)
		end
	end
	m.PrimaryPart = body
	m.Parent = parent
	return { Model = m, Body = body, Lid = lid, Lock = lock, Base = cf }
end

local function openLid(chest: any, open: boolean)
	if not chest or not chest.Lid or not chest.Lid.Parent then
		return
	end
	local closed = chest.Base * CFrame.new(0, 2.2, 0)
	local goal = if open then chest.Base * CFrame.new(0, 2.6, 1.1) * CFrame.Angles(math.rad(-70), 0, 0) else closed
	TweenService:Create(chest.Lid, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { CFrame = goal }):Play()
end

local function setVisible(model: Instance, visible: boolean)
	for _, p in model:GetDescendants() do
		if p:IsA("BasePart") then
			local base = p:GetAttribute("BaseTransparency")
			if base == nil then
				base = p.Transparency
				p:SetAttribute("BaseTransparency", base)
			end
			p.Transparency = if visible then base else 1
		elseif p:IsA("ParticleEmitter") or p:IsA("PointLight") or p:IsA("BillboardGui") then
			p.Enabled = visible
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Rewards
----------------------------------------------------------------------------------------------------

local function regionLevel(zone: any, entry: any): number
	local region = Regions.Get(entry.Zone, entry.Region)
	return (region and region.LevelMax) or zone.LevelMax or 1
end

local function markFound(player: Player, entry: any)
	local found = foundOf(player)
	if not found then
		return
	end
	found[entry.Id] = true
	call(getProfiles(), "MarkDirty", player)
	local ach = getAchievements()
	call(ach, "Progress", player, "SecretsFound", 1)
	if entry.Kind == "Shrine" then
		call(ach, "Progress", player, "PuzzlesSolved", 1)
	elseif entry.Kind == "Lore" then
		call(ach, "Progress", player, "LorePages", 1)
	elseif entry.Kind == "Cursed" then
		call(ach, "Progress", player, "CursedChests", 1)
	end
end

-- Pays `player` for `entry` and marks it found. scale: 1 (default), or a token share for a hero who already had it.
local function grant(player: Player, st: any, scale: number?)
	local entry = st.Entry
	local zone = st.Zone
	local cfg = Config.Rewards[entry.Kind] or Config.Rewards.Chest
	local s = scale or 1
	local level = st.Level
	local okLevel, heroLevel = call(getProgression(), "Level", player)
	heroLevel = if okLevel and type(heroLevel) == "number" then heroLevel else level
	local root = rootOf(player)
	local at = if root then Vector3.new(root.Position.X, zone.FloorY, root.Position.Z) else st.Position
	local gold = math.floor(10 * (cfg.Gold or 0) * Leveling.Power(level) * s)
	if gold > 0 then
		call(getInventory(), "AddGold", player, gold)
	end
	local xp = 0
	if s >= 1 and (cfg.Xp or 0) > 0 then
		xp = math.floor(Leveling.XpToNext(heroLevel) * cfg.Xp * Leveling.LevelDiffScale(level, heroLevel))
		if xp > 0 then
			call(getProgression(), "AddXp", player, xp, at)
		end
	end
	local items = 0
	if s >= 1 then
		local okStats, stats = call(getGear(), "GetStats", player)
		local magicFind = if okStats and type(stats) == "table" then (stats.MagicFind or 0) else 0
		local championId = player:GetAttribute("ChampionId")
		for i = 1, cfg.Items or 0 do
			local ok, item = call(getItems(), "RollDrop", level, {
				MagicFind = magicFind,
				Elite = true,
				MinRarity = if i == 1 then cfg.MinRarity else nil,
				ChampionId = if type(championId) == "string" then championId else nil,
			})
			if ok and type(item) == "table" then
				local a = rng:NextNumber(0, math.pi * 2)
				call(getLoot(), "Drop", player, "Item", item, at + Vector3.new(math.cos(a) * 3, 0, math.sin(a) * 3))
				items += 1
			end
		end
		if (cfg.Essence or 0) > 0 then
			call(getLoadout(), "AddEssence", player, cfg.Essence)
		end
		markFound(player, entry)
	end
	OnlineNet.Fire(player, "SecretFound", {
		Id = entry.Id,
		Kind = entry.Kind,
		Name = entry.Name,
		ZoneId = entry.Zone,
		Gold = gold,
		Xp = xp,
		Items = items,
		Essence = if s >= 1 then cfg.Essence or 0 else 0,
		Token = s < 1 or nil,
	})
	if s >= 1 then
		sendFound(player)
	end
end

----------------------------------------------------------------------------------------------------
-- Building, per kind
----------------------------------------------------------------------------------------------------

local Kinds: { [string]: any } = {}

local function shrineBase(st: any, color: Color3, glyph: string)
	local cf = st.CFrame
	local m = st.Model
	part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.6, 7, 7), Color = Color3.fromRGB(150, 140, 126), Material = Enum.Material.Slate, CanQuery = true, CFrame = cf * CFrame.new(0, 0.3, 0) * CFrame.Angles(0, 0, math.rad(90)) }, m)
	local core = part({ Name = "Core", Size = Vector3.new(2.2, 3.4, 2.2), Color = Color3.fromRGB(172, 160, 140), Material = Enum.Material.Limestone, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 2.3, 0) }, m)
	local gem = part({ Name = "Gem", Shape = Enum.PartType.Ball, Size = Vector3.one * 1.1, Color = color, Material = Enum.Material.Neon, CanQuery = true, CFrame = cf * CFrame.new(0, 4.5, 0) }, m)
	light(gem, color, 12, 1)
	sparkle(gem, color, 2, 0.25)
	label(gem, `{glyph} {st.Entry.Name}`, color, 2, 60)
	st.Core, st.Gem = core, gem
	usable(core, st.Entry.Id, st.Entry.Id, "Study the shrine", true, false, 10)
end

-- the reward chest that bursts open at a solve (gone when the shrine resets)
local function rewardChest(st: any)
	if st.RewardChest then
		return
	end
	-- in front of the shrine (behind it for the statues: the sun dial stands south of those)
	local ahead = if st.Entry.Puzzle == "Statues" then -4.5 else 4.5
	local cf = st.CFrame * CFrame.new(0, 0, ahead) * CFrame.Angles(0, math.pi, 0)
	local chest = buildChest(st.Model, cf, false)
	st.RewardChest = chest
	burst(cf.Position + Vector3.new(0, 2, 0), GOLD, 1.3)
	task.delay(0.3, function()
		openLid(chest, true)
	end)
end

local function payNear(st: any, range: number, tokenScale: number?)
	for _, player in heroesNear(st.ZoneId, st.Position, range) do
		if not hasFound(player, st.Entry.Id) then
			grant(player, st, 1)
		elseif tokenScale then
			grant(player, st, tokenScale)
		end
	end
end

-- Chest -------------------------------------------------------------------------------------------------------
Kinds.Chest = {
	Radius = 3,
	Build = function(st: any)
		st.Chest = buildChest(st.Model, st.CFrame, false)
		usable(st.Chest.Body, st.Entry.Id, st.Entry.Id, "Open the chest", true, true)
	end,
	Interact = function(st: any, player: Player, _sub: string)
		if hasFound(player, st.Entry.Id) then
			toast(player, "You have already emptied this chest.", "Info")
			return
		end
		if st.Locked then
			toast(player, "Something blocks the way to it.", "Warn")
			return
		end
		openLid(st.Chest, true)
		burst(st.Position + Vector3.new(0, 2, 0), GOLD)
		task.delay(3, function()
			openLid(st.Chest, false)
		end)
		grant(player, st)
	end,
}

-- Wall: a chest in an alcove behind a cracked wall ------------------------------------------------------------
Kinds.Wall = {
	Radius = 5.5,
	Build = function(st: any)
		local cf = st.CFrame
		st.Chest = buildChest(st.Model, cf, false)
		local stone = Color3.fromRGB(150, 130, 100)
		part({ Size = Vector3.new(8, 7, 1.4), Color = stone, Material = Enum.Material.Sandstone, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 3.5, 2.6) }, st.Model)
		for _, x in { -3.6, 3.6 } do
			part({ Size = Vector3.new(1.4, 7, 5.4), Color = stone, Material = Enum.Material.Sandstone, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(x, 3.5, 0) }, st.Model)
		end
		part({ Size = Vector3.new(8.6, 0.8, 6.2), Color = stone, Material = Enum.Material.Sandstone, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 7.3, 0.3) }, st.Model)
		st.Locked = true
		usable(st.Chest.Body, st.Entry.Id, st.Entry.Id, "Open the cache", false, true)
		local interactables = getInteractables()
		if interactables and type(interactables.AddBreakable) == "function" then
			interactables.AddBreakable({
				Id = st.Entry.Id .. "_W",
				ZoneId = st.ZoneId,
				Kind = "Wall",
				Position = (cf * CFrame.new(0, 0, -2.6)).Position,
				Yaw = select(2, cf:ToEulerAnglesYXZ()),
				Respawn = Config.BreakRespawn,
				OnBreak = function()
					st.Locked = false
					st.Chest.Body:SetAttribute("Usable", true)
				end,
				OnRestore = function()
					st.Locked = true
					st.Chest.Body:SetAttribute("Usable", false)
				end,
			})
		else
			st.Locked = false
			st.Chest.Body:SetAttribute("Usable", true)
		end
	end,
	Interact = function(st: any, player: Player, sub: string)
		Kinds.Chest.Interact(st, player, sub)
	end,
}

-- Urns: break them; the marked one hides the cache ---------------------------------------------------------
Kinds.Urns = {
	Radius = 5,
	Build = function(st: any)
		local cf = st.CFrame
		st.Chest = buildChest(st.Model, cf, false)
		setVisible(st.Chest.Model, false)
		st.Locked = true
		usable(st.Chest.Body, st.Entry.Id, st.Entry.Id, "Open the cache", false, true)
		local marked = Secrets.Hash(st.Entry.Id) % 4 + 1
		local interactables = getInteractables()
		if not (interactables and type(interactables.AddBreakable) == "function") then
			st.Locked = false
			setVisible(st.Chest.Model, true)
			st.Chest.Body:SetAttribute("Usable", true)
			return
		end
		for i = 1, 4 do
			local a = math.rad(45 + i * 90)
			local p = (cf * CFrame.new(math.cos(a) * 3.4, 0, math.sin(a) * 3.4)).Position
			interactables.AddBreakable({
				Id = `{st.Entry.Id}_U{i}`,
				ZoneId = st.ZoneId,
				Kind = "Urn",
				Position = p,
				Yaw = a,
				Mark = i == marked,
				Respawn = Config.BreakRespawn,
				OnBreak = if i == marked
					then function()
						st.Locked = false
						setVisible(st.Chest.Model, true)
						st.Chest.Body:SetAttribute("Usable", true)
						burst(st.Position + Vector3.new(0, 1.5, 0), GOLD, 0.8)
					end
					else nil,
				OnRestore = if i == marked
					then function()
						st.Locked = true
						setVisible(st.Chest.Model, false)
						st.Chest.Body:SetAttribute("Usable", false)
					end
					else nil,
			})
		end
	end,
	Interact = function(st: any, player: Player, sub: string)
		Kinds.Chest.Interact(st, player, sub)
	end,
}

-- Lore tablet -------------------------------------------------------------------------------------------------
Kinds.Lore = {
	Radius = 3,
	Build = function(st: any)
		local cf = st.CFrame
		part({ Size = Vector3.new(3.4, 0.6, 1.6), Color = Color3.fromRGB(120, 112, 104), Material = Enum.Material.Slate, CanQuery = true, CFrame = cf * CFrame.new(0, 0.3, 0) }, st.Model)
		local slab = part({ Name = "Tablet", Size = Vector3.new(2.8, 4, 0.6), Color = Color3.fromRGB(170, 160, 146), Material = Enum.Material.Limestone, CanQuery = true, CastShadow = true, CFrame = cf * CFrame.new(0, 2.6, 0) * CFrame.Angles(math.rad(-8), 0, 0) }, st.Model)
		for i = 1, 4 do
			part({ Size = Vector3.new(2 - (i % 2) * 0.4, 0.14, 0.05), Color = Color3.fromRGB(120, 220, 255), Material = Enum.Material.Neon, Transparency = 0.25, CanQuery = true, CFrame = slab.CFrame * CFrame.new(0, 1.3 - i * 0.55, -0.31) }, st.Model)
		end
		light(slab, Color3.fromRGB(120, 220, 255), 8, 0.6)
		sparkle(slab, Color3.fromRGB(160, 230, 255), 1, 0.2)
		usable(slab, st.Entry.Id, st.Entry.Id, "Read the tablet", true, true)
	end,
	Interact = function(st: any, player: Player, _sub: string)
		OnlineNet.Fire(player, "SecretLore", { Id = st.Entry.Id })
		if not hasFound(player, st.Entry.Id) then
			grant(player, st)
		end
	end,
}

-- Shrine puzzles ----------------------------------------------------------------------------------------------
local PUZZLE_HINT = {
	Braziers = "Light the braziers in the order of their marks: one, two, then three.",
	Plates = `Step on all four plates within {Config.PlateWindow} seconds.`,
	Statues = "Turn the statues until all three gaze upon the sun dial.",
}

local function resetPuzzle(st: any)
	st.Solved = false
	st.ResetAt = nil
	if st.RewardChest then
		st.RewardChest.Model:Destroy()
		st.RewardChest = nil
	end
	if st.Gem then
		st.Gem.Color = st.GemColor
	end
	local puzzle = st.Entry.Puzzle
	if puzzle == "Braziers" then
		st.Next = 1
		for _, b in st.Braziers do
			b.Lit = false
			b.Fire.Enabled = false
			b.Light.Enabled = false
			b.Part:SetAttribute("Usable", true)
		end
	elseif puzzle == "Plates" then
		st.WindowEnd = nil
		for _, p in st.Plates do
			p.Lit = false
			p.Glow.Transparency = 0.85
		end
	elseif puzzle == "Statues" then
		for i, s in st.Statues do
			s.Facing = ((s.Target + i + (Secrets.Hash(st.Entry.Id) % 2)) % 4) + 1
			if s.Facing == s.Target then
				s.Facing = s.Facing % 4 + 1
			end
			s.Model:PivotTo(CFrame.lookAt(s.Position, s.Position + DIRS[s.Facing]))
			s.Part:SetAttribute("Usable", true)
		end
	end
end

local function solve(st: any)
	if st.Solved then
		return
	end
	st.Solved = true
	st.ResetAt = os.clock() + Config.PuzzleReset
	if st.Gem then
		st.Gem.Color = GOLD
	end
	if st.Braziers then
		for _, b in st.Braziers do
			b.Part:SetAttribute("Usable", false)
		end
	end
	if st.Statues then
		for _, s in st.Statues do
			s.Part:SetAttribute("Usable", false)
		end
	end
	rewardChest(st)
	local near = heroesNear(st.ZoneId, st.Position, Config.PuzzleRewardRange)
	for _, player in near do
		toast(player, `{st.Entry.Name}: the puzzle is solved!`, "Loot")
	end
	payNear(st, Config.PuzzleRewardRange, nil)
end

Kinds.Shrine = {
	Radius = 11,
	Build = function(st: any)
		local puzzle = st.Entry.Puzzle
		local cf = st.CFrame
		local h = Secrets.Hash(st.Entry.Id)
		st.GemColor = if puzzle == "Braziers" then FLAME elseif puzzle == "Plates" then Color3.fromRGB(120, 230, 170) else Color3.fromRGB(150, 200, 255)
		shrineBase(st, st.GemColor, "★")
		if puzzle == "Braziers" then
			-- three braziers round the shrine; their order (pips) is a hashed permutation of their places
			local perms = { { 1, 2, 3 }, { 1, 3, 2 }, { 2, 1, 3 }, { 2, 3, 1 }, { 3, 1, 2 }, { 3, 2, 1 } }
			local order = perms[h % 6 + 1]
			st.Braziers = {}
			for i = 1, 3 do
				local a = math.rad(i * 120 + 30)
				local bcf = cf * CFrame.new(math.cos(a) * 8, 0, math.sin(a) * 8)
				part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(3, 1, 1), Color = Color3.fromRGB(90, 80, 72), Material = Enum.Material.Slate, CanQuery = true, CastShadow = true, CFrame = bcf * CFrame.new(0, 1.5, 0) * CFrame.Angles(0, 0, math.rad(90)) }, st.Model)
				local bowl = part({ Name = "Bowl", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.8, 2.6, 2.6), Color = Color3.fromRGB(70, 56, 46), Material = Enum.Material.Metal, CanQuery = true, CFrame = bcf * CFrame.new(0, 3.2, 0) * CFrame.Angles(0, 0, math.rad(90)) }, st.Model)
				for pip = 1, order[i] do
					part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 0.4, Color = GOLD, Material = Enum.Material.Neon, CanQuery = true, CFrame = bcf * CFrame.new((pip - (order[i] + 1) / 2) * 0.55, 1.6, -0.55) }, st.Model)
				end
				local fire = Instance.new("ParticleEmitter")
				fire.Color = ColorSequence.new(FLAME, Color3.fromRGB(255, 80, 30))
				fire.LightEmission = 1
				fire.Rate = 40
				fire.Lifetime = NumberRange.new(0.4, 0.8)
				fire.Speed = NumberRange.new(3, 6)
				fire.SpreadAngle = Vector2.new(12, 12)
				fire.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 0.2) })
				fire.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
				fire.EmissionDirection = Enum.NormalId.Right -- the cylinder's axis points up (rotated 90 degrees)
				fire.Enabled = false
				fire.Parent = bowl
				local l = light(bowl, FLAME, 16, 2)
				l.Enabled = false
				usable(bowl, st.Entry.Id, `{st.Entry.Id}:b{i}`, "Light the brazier", true, false, 9)
				table.insert(st.Braziers, { Part = bowl, Order = order[i], Fire = fire, Light = l, Lit = false })
			end
		elseif puzzle == "Plates" then
			st.Plates = {}
			for i = 1, 4 do
				local a = math.rad(i * 90 + 45)
				local pcf = cf * CFrame.new(math.cos(a) * 9, 0, math.sin(a) * 9)
				part({ Size = Vector3.new(4.4, 0.3, 4.4), Color = Color3.fromRGB(110, 104, 96), Material = Enum.Material.Slate, CanQuery = true, CFrame = pcf * CFrame.new(0, 0.15, 0) }, st.Model)
				local glow = part({ Size = Vector3.new(3.6, 0.06, 3.6), Color = Color3.fromRGB(120, 230, 170), Material = Enum.Material.Neon, Transparency = 0.85, CanQuery = true, CFrame = pcf * CFrame.new(0, 0.33, 0) }, st.Model)
				table.insert(st.Plates, { Position = pcf.Position, Glow = glow, Lit = false })
			end
		elseif puzzle == "Statues" then
			-- a sun dial south of the shrine (world-aligned, like the statues' four facings); three statues west, east
			-- and south of it, each must face it
			st.Dial = cf.Position + Vector3.new(0, 0, 5)
			local dialCf = CFrame.new(st.Dial)
			part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, 4.2, 4.2), Color = Color3.fromRGB(200, 184, 150), Material = Enum.Material.Marble, CanQuery = true, CFrame = dialCf * CFrame.new(0, 0.85, 0) * CFrame.Angles(0, 0, math.rad(90)) }, st.Model)
			part({ ClassName = "WedgePart", Size = Vector3.new(0.3, 1.6, 1.8), Color = GOLD, Material = Enum.Material.Metal, CanQuery = true, CFrame = dialCf * CFrame.new(0, 1.85, 0) }, st.Model)
			st.Statues = {}
			for i, side in { Vector3.new(7, 0, 0), Vector3.new(-7, 0, 0), Vector3.new(0, 0, 7) } do
				local pos = st.Dial + side
				local toDial = flat(st.Dial - pos)
				local target = 1
				local best = -2
				for d, dir in DIRS do
					local dot = dir:Dot(toDial.Unit)
					if dot > best then
						best, target = dot, d
					end
				end
				local sm = Instance.new("Model")
				sm.Name = "Statue" .. i
				local body = part({ Name = "Body", Size = Vector3.new(1.8, 4.4, 1.4), Color = Color3.fromRGB(186, 178, 166), Material = Enum.Material.Marble, CanQuery = true, CastShadow = true, CFrame = CFrame.new(pos + Vector3.new(0, 2.9, 0)) }, sm)
				part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 1.4, Color = Color3.fromRGB(196, 188, 176), Material = Enum.Material.Marble, CanQuery = true, CFrame = CFrame.new(pos + Vector3.new(0, 5.7, 0)) }, sm)
				part({ Size = Vector3.new(0.5, 0.5, 2.2), Color = Color3.fromRGB(186, 178, 166), Material = Enum.Material.Marble, CanQuery = true, CFrame = CFrame.new(pos + Vector3.new(0, 3.9, -1.5)) }, sm)
				part({ Shape = Enum.PartType.Ball, Size = Vector3.one * 0.35, Color = Color3.fromRGB(150, 200, 255), Material = Enum.Material.Neon, CanQuery = true, CFrame = CFrame.new(pos + Vector3.new(0, 5.8, -0.65)) }, sm)
				part({ Size = Vector3.new(2.4, 0.7, 2.4), Color = Color3.fromRGB(130, 122, 112), Material = Enum.Material.Slate, CanQuery = true, CFrame = CFrame.new(pos + Vector3.new(0, 0.35, 0)) }, sm)
				sm.PrimaryPart = body
				sm.Parent = st.Model
				-- pivot on the floor point so turning keeps it in place
				sm.WorldPivot = CFrame.new(pos)
				usable(body, st.Entry.Id, `{st.Entry.Id}:t{i}`, "Turn the statue", true, false, 8)
				table.insert(st.Statues, { Model = sm, Part = body, Position = pos, Target = target, Facing = target })
			end
		end
		resetPuzzle(st)
	end,
	Interact = function(st: any, player: Player, sub: string)
		local puzzle = st.Entry.Puzzle
		if sub == "" then
			local text = if st.Solved then "The shrine rests. It will stir again soon." else PUZZLE_HINT[puzzle] or "The shrine is silent."
			if hasFound(player, st.Entry.Id) then
				text ..= " (You have claimed its gift already.)"
			end
			toast(player, `{st.Entry.Name}: {text}`, "Info")
			return
		end
		if st.Solved then
			return
		end
		local kind, index = string.match(sub, "^(%a)(%d)$")
		local i = tonumber(index)
		if puzzle == "Braziers" and kind == "b" and i and st.Braziers[i] then
			local b = st.Braziers[i]
			if b.Lit then
				return
			end
			if b.Order == st.Next then
				b.Lit = true
				b.Fire.Enabled = true
				b.Light.Enabled = true
				b.Part:SetAttribute("Usable", false)
				st.Next += 1
				if st.Next > #st.Braziers then
					solve(st)
				end
			else
				burst(b.Part.Position + Vector3.new(0, 1, 0), Color3.fromRGB(90, 80, 90), 0.6)
				for _, p in heroesNear(st.ZoneId, st.Position, 40) do
					toast(p, "The flames gutter out. Wrong order.", "Warn")
				end
				resetPuzzle(st)
			end
		elseif puzzle == "Statues" and kind == "t" and i and st.Statues[i] then
			local s = st.Statues[i]
			s.Facing = s.Facing % 4 + 1
			local goal = CFrame.lookAt(s.Position, s.Position + DIRS[s.Facing])
			local value = Instance.new("CFrameValue")
			value.Value = s.Model:GetPivot()
			value.Changed:Connect(function(c: CFrame)
				if s.Model.Parent then
					s.Model:PivotTo(c)
				end
			end)
			local tween = TweenService:Create(value, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Value = goal })
			tween:Play()
			tween.Completed:Connect(function()
				value:Destroy()
			end)
			local all = true
			for _, other in st.Statues do
				if other.Facing ~= other.Target then
					all = false
				end
			end
			if all then
				task.delay(0.4, function()
					solve(st)
				end)
			end
		end
	end,
	Tick = function(st: any, t: number)
		if st.Solved then
			if st.ResetAt and t >= st.ResetAt then
				resetPuzzle(st)
			end
			return
		end
		if st.Entry.Puzzle ~= "Plates" then
			return
		end
		local heroes = heroesNear(st.ZoneId, st.Position, 30)
		if #heroes == 0 and not st.WindowEnd then
			return
		end
		for _, plate in st.Plates do
			if not plate.Lit then
				for _, player in heroes do
					local root = rootOf(player)
					if root and flat(root.Position - plate.Position).Magnitude <= Config.PlateRadius then
						plate.Lit = true
						plate.Glow.Transparency = 0.05
						st.WindowEnd = st.WindowEnd or (t + Config.PlateWindow)
						break
					end
				end
			end
		end
		local lit = 0
		for _, plate in st.Plates do
			if plate.Lit then
				lit += 1
			end
		end
		if lit == #st.Plates then
			solve(st)
		elseif st.WindowEnd and t >= st.WindowEnd then
			for _, p in heroesNear(st.ZoneId, st.Position, 40) do
				toast(p, "The plates sink back into the floor. Too slow!", "Warn")
			end
			resetPuzzle(st)
		end
	end,
}

-- Cursed chest ------------------------------------------------------------------------------------------------
local function cursedPool(st: any): ({ any }, number, number)
	local zone = st.Zone
	for _, camp in zone.CampList or {} do
		if camp.Region == st.Entry.Region and camp.Def and camp.Def.Mobs then
			return camp.Def.Mobs, camp.LevelMin, camp.LevelMax
		end
	end
	local first = zone.CampList and zone.CampList[1]
	if first and first.Def and first.Def.Mobs then
		return first.Def.Mobs, st.Level, st.Level
	end
	return {}, st.Level, st.Level
end

local function pickWeighted(entries: any): string?
	local total = 0
	for _, e in entries or {} do
		total += tonumber(e[2]) or 1
	end
	if total <= 0 then
		return nil
	end
	local roll = rng:NextNumber(0, total)
	for _, e in entries do
		roll -= tonumber(e[2]) or 1
		if roll <= 0 then
			return e[1]
		end
	end
	return entries[#entries][1]
end

local function despawnCursed(st: any)
	local mobs = getMobs()
	for model in st.Mobs or {} do
		cursedMobs[model] = nil
		if model.Parent then
			if mobs and type(mobs.Despawn) == "function" then
				pcall(mobs.Despawn, model)
			else
				model:Destroy()
			end
		end
	end
	st.Mobs = {}
end

local function cursedWave(st: any)
	local mobs = getMobs()
	if not mobs or type(mobs.Spawn) ~= "function" then
		return
	end
	local zone = st.Zone
	local pool, _, maxLevel = cursedPool(st)
	local heroes = #heroesNear(st.ZoneId, st.Position, Config.CursedRange)
	local count = rng:NextInteger(Config.CursedCount[1], Config.CursedCount[2]) + math.max(heroes - 1, 0)
	local finalWave = st.Wave >= Config.CursedWaves
	local interactables = getInteractables()
	for n = 1, count do
		local mobId = pickWeighted(pool)
		if not mobId or not (MobsData and MobsData.Defs and MobsData.Defs[mobId]) then
			continue
		end
		local a = rng:NextNumber(0, math.pi * 2)
		local raw = st.Position + Vector3.new(math.cos(a) * 9, 0, math.sin(a) * 9)
		local spot = if interactables and interactables.FreeSpot then interactables.FreeSpot(zone, raw, 2.5) else raw
		local level = math.min(maxLevel + 1, Leveling.MaxLevel or 80)
		local elite = if finalWave and n == 1 then "Champion" else nil
		local ok, model = pcall(mobs.Spawn, mobId, spot, {
			Region = zone.Region,
			Level = level,
			World = true,
			Leash = { Center = st.Position, Radius = 60 },
			SafeZones = zone.SafeZones,
			HealthMult = Leveling.MobHealthMult(level, mobId) * 1.2,
			DamageMult = Leveling.MobDamageMult(level, mobId),
			Elite = elite,
		})
		if ok and typeof(model) == "Instance" then
			model:SetAttribute("ZoneId", zone.Id)
			model:SetAttribute("Cursed", st.Entry.Id)
			if st.Entry.Region then
				model:SetAttribute("Region", st.Entry.Region)
			end
			st.Mobs[model] = true
			cursedMobs[model] = st
		else
			warnOnce("cursed:" .. tostring(mobId), `cursed wave mob {mobId} failed: {model}`)
		end
	end
	burst(st.Position + Vector3.new(0, 2, 0), CURSE, 1.4)
end

Kinds.Cursed = {
	Radius = 4,
	Build = function(st: any)
		st.Chest = buildChest(st.Model, st.CFrame, true)
		st.Phase = "Sealed"
		st.Mobs = {}
		usable(st.Chest.Body, st.Entry.Id, st.Entry.Id, "Break the seal", true, false)
		label(st.Chest.Lock, `▼ {st.Entry.Name}`, CURSE, 3, 45)
	end,
	Interact = function(st: any, player: Player, _sub: string)
		if st.Phase ~= "Sealed" then
			if st.Phase == "Active" then
				toast(player, "The curse is already loose. Fight!", "Warn")
			else
				toast(player, "The seal is reforming. Come back soon.", "Info")
			end
			return
		end
		st.Phase = "Active"
		st.Wave = 1
		st.EndsAt = os.clock() + Config.CursedTime
		st.NextWaveAt = nil
		st.Starter = player
		st.Chest.Body:SetAttribute("Usable", false)
		st.Chest.Body:SetAttribute("Verb", "Survive the curse")
		for _, p in heroesNear(st.ZoneId, st.Position, Config.CursedRange + 20) do
			toast(p, `{st.Entry.Name}: the seal breaks! Survive the curse.`, "Warn")
		end
		cursedWave(st)
	end,
	Tick = function(st: any, t: number)
		if st.Phase == "Cooling" then
			if t >= (st.CoolUntil or 0) then
				st.Phase = "Sealed"
				openLid(st.Chest, false)
				st.Chest.Body:SetAttribute("Verb", "Break the seal")
				st.Chest.Body:SetAttribute("Usable", true)
			end
			return
		end
		if st.Phase ~= "Active" then
			return
		end
		local alive = 0
		for model in st.Mobs do
			if model.Parent and CombatService.IsAlive(model) then
				alive += 1
			else
				st.Mobs[model] = nil
				cursedMobs[model] = nil
			end
		end
		local heroes = heroesNear(st.ZoneId, st.Position, 120)
		if t >= st.EndsAt or #heroes == 0 then
			for _, p in heroesNear(st.ZoneId, st.Position, Config.CursedRange + 40) do
				toast(p, `{st.Entry.Name}: the curse reseals the chest.`, "Warn")
			end
			despawnCursed(st)
			st.Phase = "Cooling"
			st.CoolUntil = t + Config.CursedCooldown * 0.5
			return
		end
		if alive == 0 then
			if st.Wave < Config.CursedWaves then
				if not st.NextWaveAt then
					st.NextWaveAt = t + 2.5
				elseif t >= st.NextWaveAt then
					st.NextWaveAt = nil
					st.Wave += 1
					cursedWave(st)
				end
			else
				st.Phase = "Cooling"
				st.CoolUntil = t + Config.CursedCooldown
				openLid(st.Chest, true)
				burst(st.Position + Vector3.new(0, 2, 0), GOLD, 1.4)
				payNear(st, Config.CursedRange, 0.25)
			end
		end
	end,
}

----------------------------------------------------------------------------------------------------
-- Zone build
----------------------------------------------------------------------------------------------------

local function secretsFolder(zone: any): Folder?
	local root = zone.Folder
	if not root then
		return nil
	end
	local folder = root:FindFirstChild("Secrets")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Secrets"
		folder.Parent = root
	end
	return folder :: Folder
end

local function buildZone(zone: any)
	local folder = secretsFolder(zone)
	if not folder then
		return
	end
	local interactables = getInteractables()
	for _, entry in Secrets.ForZone(zone.Id) do
		local kind = Kinds[entry.Kind]
		local spot = Secrets.LocalSpot(entry, Regions.Get)
		if not kind or not spot then
			warnOnce("place:" .. entry.Id, `{entry.Id}: no kind {entry.Kind} or region {entry.Region} in {zone.Id}`)
			continue
		end
		local world = zone.World(spot)
		if interactables and type(interactables.FreeSpot) == "function" then
			world = interactables.FreeSpot(zone, world, kind.Radius)
		end
		local yaw = math.rad((Secrets.Hash(entry.Id) // 7) % 360)
		-- chests and tablets face the region centre (you walk up to their front)
		local region = Regions.Get(entry.Zone, entry.Region)
		if region and (entry.Kind ~= "Shrine") then
			local c = zone.World(region.Center)
			local d = flat(c - world)
			if d.Magnitude > 1 then
				yaw = math.atan2(-d.X, -d.Z)
			end
		end
		local model = Instance.new("Model")
		model.Name = entry.Id
		model:SetAttribute("SecretId", entry.Id)
		model:SetAttribute("SecretKind", entry.Kind)
		model.Parent = folder
		local st = {
			Entry = entry,
			Zone = zone,
			ZoneId = zone.Id,
			Position = world,
			CFrame = CFrame.new(world) * CFrame.Angles(0, yaw, 0),
			Model = model,
			Level = regionLevel(zone, entry),
		}
		states[entry.Id] = st
		local ok, err = pcall(kind.Build, st)
		if not ok then
			warn(`[SecretsService] building {entry.Id} failed: {err}`)
		end
	end
end

function SecretsService.Position(id: string): Vector3?
	local st = states[id]
	return st and st.Position
end

----------------------------------------------------------------------------------------------------
-- Network
----------------------------------------------------------------------------------------------------

local function onInteract(player: Player, uid: any, objectId: any)
	if uid ~= UID or not OnlineNet.IsString(objectId, 40) then
		return
	end
	local t = os.clock()
	if t - (lastUse[player] or 0) < INTERACT_COOLDOWN then
		return
	end
	lastUse[player] = t
	local id, sub = string.match(objectId, "^([%w_]+):?(%w*)$")
	local st = id and states[id]
	if not st or zoneOf(player) ~= st.ZoneId then
		return
	end
	local root = rootOf(player)
	if not root or flat(root.Position - st.Position).Magnitude > 22 then
		return
	end
	if not hero(player) then
		return
	end
	local kind = Kinds[st.Entry.Kind]
	if kind and kind.Interact then
		local ok, err = pcall(kind.Interact, st, player, sub or "")
		if not ok then
			warn(`[SecretsService] {st.Entry.Id} interact failed: {err}`)
		end
	end
end

local function findPlayer(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

local function registerDebug()
	local training = getTraining()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	local register = training.RegisterDebugCommand
	-- RevealSecrets(playerName?): every secret of the hero's zone on their map and as light columns
	register("RevealSecrets", function(name: any)
		local player = findPlayer(name)
		local zoneId = player and zoneOf(player)
		if not player or not zoneId then
			return "no hero in the world"
		end
		local list = {}
		for _, entry in Secrets.ForZone(zoneId) do
			local st = states[entry.Id]
			if st then
				table.insert(list, { Id = entry.Id, Kind = entry.Kind, Name = entry.Name, Position = st.Position, Found = hasFound(player, entry.Id) })
			end
		end
		OnlineNet.Fire(player, "SecretsReveal", { ZoneId = zoneId, List = list })
		return `{#list} secrets in {zoneId}`
	end)
	register("SecretsState", function(zoneId: any)
		local out = {}
		for id, st in states do
			if zoneId == nil or st.ZoneId == zoneId then
				out[id] = { Kind = st.Entry.Kind, Region = st.Entry.Region, Position = st.Position, Phase = st.Phase, Solved = st.Solved, Locked = st.Locked }
			end
		end
		return out
	end)
	register("SecretsReset", function(name: any)
		local player = findPlayer(name)
		local h = player and hero(player)
		if not h then
			return "no hero"
		end
		h.Secrets = {}
		call(getProfiles(), "MarkDirty", player)
		sendFound(player :: Player)
		return true
	end)
	register("SecretSolve", function(id: any)
		local st = type(id) == "string" and states[id]
		if not st then
			return "unknown or unbuilt secret"
		end
		if st.Entry.Kind == "Shrine" then
			solve(st)
		elseif st.Entry.Kind == "Cursed" and st.Phase == "Active" then
			despawnCursed(st)
			st.Wave = Config.CursedWaves
		end
		return true
	end)
end

function SecretsService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.On("EventInteract", onInteract)
	OnlineNet.On("GetState", function(player: Player)
		task.delay(1, function()
			if player.Parent == Players then
				sendFound(player)
			end
		end)
	end)
	Players.PlayerRemoving:Connect(function(player)
		lastUse[player] = nil
	end)
	-- the hero arrives (or changes zone): the found list for the counts
	local function watch(player: Player)
		player:GetAttributeChangedSignal("InWorld"):Connect(function()
			if player:GetAttribute("InWorld") == true then
				task.delay(2, function()
					if player.Parent == Players then
						sendFound(player)
					end
				end)
			end
		end)
	end
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)

	local ZoneIndex: any = nil
	do
		local ok, result = pcall(require, Online.Zones.Index)
		ZoneIndex = if ok then result else nil
	end
	local slow, fast = 0, 0
	RunService.Heartbeat:Connect(function(dt: number)
		slow += dt
		fast += dt
		if slow >= 2 then
			slow = 0
			for _, zoneId in (ZoneIndex and ZoneIndex.Zones) or { "Outskirts" } do
				if not builtZones[zoneId] then
					local zone = zoneRecord(zoneId)
					if zone then
						builtZones[zoneId] = true
						local ok, err = pcall(buildZone, zone)
						if not ok then
							warn(`[SecretsService] {zoneId} failed: {err}`)
						end
					end
				end
			end
		end
		if fast >= 0.2 then
			fast = 0
			local t = os.clock()
			for _, st in states do
				local kind = Kinds[st.Entry.Kind]
				if kind and kind.Tick then
					local ok, err = pcall(kind.Tick, st, t)
					if not ok then
						warnOnce("tick:" .. st.Entry.Id, `{st.Entry.Id} tick failed: {err}`)
					end
				end
			end
		end
	end)
	task.defer(registerDebug)
end

return SecretsService
