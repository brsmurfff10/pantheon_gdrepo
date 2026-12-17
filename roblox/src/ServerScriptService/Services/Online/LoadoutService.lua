-- Pantheon Online ability loadouts (ONLINE.md "Overhaul: the Godforged" / "Ability customization"): the hero's
-- equipped abilities, their ranks and runes, Vessel changes, and Echo / rune drops.
--
-- Data lives on the hero (ProfileService.Active): Loadout = { [slot] = abilityId }, Abilities = { [abilityId] =
-- { Rank } }, Runes = { [runeId] = count }, Sockets = { [abilityId] = { runeId | false, runeId | false } }, Essence;
-- gold is the profile's. Shared/Online/Codex says what fits where and what it costs; Shared/Online/Runes what runes do.
--
-- On the body. While a player is InWorld (CharacterService.MatchCharacterReady, the OnlineLevel attribute changing,
-- every loadout change) and in Online dungeon runs (Apply / Clear, called by their owner), the hero's character gets
-- Ability_<slot> attributes (Shared/Loadout): the slot's ability when the hero's level has unlocked the slot
-- (Codex.SlotUnlockLevel) and it can be equipped, else "" (AbilityService rejects a "" slot as "Locked"). Arena, VS AI,
-- practice and Trials characters never get them, and every hook below returns at once for a model this service didn't
-- apply, so those modes are unchanged.
--
-- Combat (only for applied hero models; effects keyed by the AbilityId a hit carries):
--   rank       damage x Codex.RankDamage(rank) (CombatService.DamageFilters), cooldown x Codex.RankCooldown(rank)
--              (CooldownService.DurationFilters, by the slot's ability). Healing: the hero's heals (StatListeners
--              "Healing" carry no ability) get x RankDamage(the mean rank of its equipped healing abilities).
--   runes      Damage / conditional Damage (filter), Cooldown (filter), Leech and OnHit procs
--              (CombatService.DamagedListeners; proc damage carries AbilityId "Rune_<id>" and never procs again),
--              OnCast (AbilityService.CastListeners), signature runes -> their Trials ability boon through
--              BoonService.SetLayer(player, "Runes", ...) while the ability is equipped. CombatEvent "RuneProc"
--              { Rune, Source, Position, Targets } for the FX.
--
-- Drops (LootService calls RollDrops on a world mob's death and Grant on pickup; Echoes and runes are not bag items):
--   elite  ~6% an Echo, ~6% a rune;  boss  1 Echo + 2 runes;  normal  0.4% a rune;  summoned mobs nothing.
--   Grant("Echo"): unlocks the ability at rank 1, or (already unlocked) becomes Codex.EchoEssence(id) Essence.
--
-- OnlineAction handled (all validated; "where" = Studio anywhere, else as listed):
--   ("SetLoadout", slot, abilityId)   Codex.CanEquip; out of the world, or in a safe zone. The ability moves out of
--                                     any other slot it was in (the two swap when they fit).
--   ("ClearSlot", slot)               same places
--   ("ChangeVessel", championId)      near the shrine of Helios' Rest or in a safe zone: the hero's ChampionId, the
--                                     body respawns in place, signatures of the old Vessel are unequipped and the new
--                                     Vessel's signatures unlocked
--   ("RankUp", abilityId)             gold + Essence (Codex.RankCost), in a safe zone
--   ("Socket", abilityId, socketIndex, runeId?)   puts a rune from the stack in (nil: takes it out), in a safe zone
--   ("BuyAbility", abilityId)         the Oracle: Codex OracleCost (gold + Essence), in a safe zone
--   ("GetState")                      re-sends "Abilities"
--   Studio only: ("DebugUnlockAll"), ("DebugGiveRunes", count?)
-- OnlineEvent fired: "Abilities" { Loadout = { [slot] = abilityId }, Applied = { [slot] = abilityId | "" } (what the
--   body has now), Unlocked = { [abilityId] = { Rank } }, Runes = { [runeId] = count }, Sockets = { [abilityId] =
--   { runeId | false, runeId | false } }, Essence, Gold, Level, SlotLevels = { [slot] = level }, Vessel = championId }
--   on load, on hero creation, on GetState and after every change; "Toast".
--
-- API:
--   LoadoutService.Apply(player, character)   sets the Ability_<slot> attributes + combat hooks for this body
--   LoadoutService.Clear(character)           removes them (and the rune boons when the player has no applied body)
--   LoadoutService.Publish(player)
--   LoadoutService.Grant(player, kind, data) -> boolean     kind "Echo" { AbilityId } / "Rune" { RuneId, Count? }
--   LoadoutService.GrantEcho(player, abilityId?) -> boolean  (quest rewards; nil / not a string: a rolled boss Echo)
--   LoadoutService.GrantRune(player, runeId, count?) -> boolean
--   LoadoutService.AddEssence(player, amount) -> boolean
--   LoadoutService.RollEcho(player, boss?) -> abilityId?      LoadoutService.RollRune(player) -> runeId?
--   LoadoutService.RollDrops(player, info) -> { { Kind, AbilityId? , RuneId?, Count? } }   info { Elite, Boss,
--                                                           Summoned, Level }
--   LoadoutService.SetLoadout / ClearSlot / ChangeVessel / RankUp / Socket / BuyAbility (player, ...) -> (ok, reason?)
--   LoadoutService.Changed: Signal (player, hero)
--   LoadoutService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Loadout = require(ReplicatedStorage.Shared.Loadout)
local Codex = require(ReplicatedStorage.Shared.Online.Codex)
local Runes = require(ReplicatedStorage.Shared.Online.Runes)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CooldownService = require(Services.CooldownService)
local CharacterStateService = require(Services.CharacterStateService)
local OnlineNet = require(script.Parent.OnlineNet)

local LoadoutService = {}
LoadoutService.Changed = Signal.new() -- (player, hero)

local IS_STUDIO = RunService:IsStudio()
local RUNE_LAYER = "Runes"
local MAX_ESSENCE = 1e12
local MAX_RUNE_STACK = 99999
local SHRINE_RANGE = 30
-- drop chances (per tagged player per kill)
local ELITE_ECHO, ELITE_RUNE = 0.06, 0.06
local BOSS_RUNES = 2
local NORMAL_RUNE = 0.004
local SIGNATURE_RUNE_SHARE = 0.12 -- of rune drops

local getProfile = OnlineNet.Lazy("Online/ProfileService")
local getWorld = OnlineNet.Lazy("Online/WorldService")
local getInventory = OnlineNet.Lazy("Online/InventoryService")
local getBoons = OnlineNet.Lazy("Trials/BoonService")
local getAbilities = OnlineNet.Lazy("AbilityService")
local getCharacters = OnlineNet.Lazy("CharacterService")
local getTeams = OnlineNet.Lazy("TeamService")
local getSpawns = OnlineNet.Lazy("SpawnService")

type AbilityMods = {
	Rank: number,
	Damage: number, -- multiplier (rank x unconditional damage runes)
	Cooldown: number, -- multiplier
	Leech: number,
	Conditional: { any }, -- rune effects with VsBelow / VsFull
	OnHit: { { Rune: string, Effect: any } },
	OnCast: { { Rune: string, Effect: any } },
}
type Mods = { ByAbility: { [string]: AbilityMods }, HealMult: number, Boons: { [string]: string } }

local heroModels: { [Model]: Player } = setmetatable({}, { __mode = "k" }) :: any
local hooked: { [Model]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local mods: { [Player]: Mods } = {}
local sundered: { [Model]: { Until: number, Amp: number } } = setmetatable({}, { __mode = "k" }) :: any
local procReady: { [Player]: { [string]: number } } = {}
local procDepth = 0
local healGuard = false
local rng = Random.new()
local started = false

local combatEvent: RemoteEvent? = nil

-- Helpers ------------------------------------------------------------------------------------------------------

local function call(module: any, name: string, ...): (boolean, any)
	if module and type(module[name]) == "function" then
		return pcall(module[name], ...)
	end
	return false, nil
end

local function toast(player: Player, text: string, kind: string?)
	OnlineNet.Toast(player, text, kind or "Info")
end

local function now(): number
	return os.clock()
end

local function heroOf(player: Player): any
	local ok, hero = call(getProfile(), "Active", player)
	return if ok and type(hero) == "table" then hero else nil
end

local function profileOf(player: Player): any
	local ok, profile = call(getProfile(), "Get", player)
	return if ok and type(profile) == "table" then profile else nil
end

local function inWorld(player: Player): boolean
	return player:GetAttribute("InWorld") == true
end

local function rootOf(model: Model?): BasePart?
	local root = model and model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function positionOf(model: Model?): Vector3?
	local root = rootOf(model)
	return if root then root.Position else nil
end

local function fireCombat(kind: string, data: any)
	if not combatEvent then
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		local remote = remotes and remotes:FindFirstChild("CombatEvent")
		combatEvent = if remote and remote:IsA("RemoteEvent") then remote else nil
	end
	if combatEvent then
		combatEvent:FireAllClients(kind, data)
	end
end

local function championPlayable(championId: any): boolean
	local def = type(championId) == "string" and ChampionDefinitions[championId]
	return def ~= nil and def ~= false and (def :: any).Playable ~= false and type((def :: any).Abilities) == "table"
		and next((def :: any).Abilities) ~= nil
end

local function displayName(id: string): string
	local entry = Codex.Get(id)
	return if entry then entry.Name else id
end

local function rankOf(hero: any, id: string): number
	local entry = hero.Abilities[id]
	return if type(entry) == "table" and type(entry.Rank) == "number" then math.clamp(entry.Rank, 1, Codex.MaxRank) else 1
end

local function slotOpen(hero: any, slot: string): boolean
	return (hero.Level or 1) >= Codex.SlotUnlockLevel(slot)
end

-- Could `id` sit in `slot` ignoring the slot's level (a kit R is kept in the loadout before level 6)?
local function fitsIgnoringLevel(hero: any, id: any, slot: string): boolean
	local entry = Codex.Get(id)
	if not entry or entry.Group ~= Codex.SlotGroup(slot) then
		return false
	end
	if entry.Signature and hero.ChampionId ~= entry.Champion then
		return false
	end
	return Codex.IsUnlocked(hero, id)
end

-- Fills missing tables, unlocks the Vessel's signatures, and drops loadout entries that no longer fit.
local function ensureHero(hero: any)
	hero.Loadout = if type(hero.Loadout) == "table" then hero.Loadout else {}
	hero.Abilities = if type(hero.Abilities) == "table" then hero.Abilities else {}
	hero.Runes = if type(hero.Runes) == "table" then hero.Runes else {}
	hero.Sockets = if type(hero.Sockets) == "table" then hero.Sockets else {}
	hero.Essence = if type(hero.Essence) == "number" then hero.Essence else 0
	for _, entry in Codex.ForChampion(hero.ChampionId) do
		if entry.Signature and not hero.Abilities[entry.Id] then
			hero.Abilities[entry.Id] = { Rank = 1 }
		end
	end
	local seen: { [string]: boolean } = {}
	for _, slot in Codex.Slots do
		local id = hero.Loadout[slot]
		if id ~= nil and (seen[id] or not fitsIgnoringLevel(hero, id, slot)) then
			hero.Loadout[slot] = nil
		elseif id ~= nil then
			seen[id] = true
		end
	end
	for slot in hero.Loadout do
		if not Codex.SlotGroup(slot) then
			hero.Loadout[slot] = nil
		end
	end
end

-- What the body gets in each slot: the ability, or "" when the slot is locked or empty.
local function appliedLoadout(hero: any): { [string]: string }
	local out = {}
	for _, slot in Codex.Slots do
		local id = hero.Loadout[slot]
		out[slot] = if id and slotOpen(hero, slot) and fitsIgnoringLevel(hero, id, slot) then id else ""
	end
	return out
end

local function socketsOf(hero: any, id: string): { any }
	local pair = hero.Sockets[id]
	if type(pair) ~= "table" then
		return { false, false }
	end
	return { pair[1] or false, pair[2] or false }
end

-- Mods -----------------------------------------------------------------------------------------------------------

local function buildMods(player: Player, hero: any)
	local byAbility: { [string]: AbilityMods } = {}
	local boons: { [string]: string } = {}
	local healRanks, healCount = 0, 0
	for _, id in appliedLoadout(hero) do
		if id == "" then
			continue
		end
		local rank = rankOf(hero, id)
		local m: AbilityMods = {
			Rank = rank,
			Damage = Codex.RankDamage(rank),
			Cooldown = Codex.RankCooldown(rank),
			Leech = 0,
			Conditional = {},
			OnHit = {},
			OnCast = {},
		}
		local sockets = socketsOf(hero, id)
		for i = 1, Codex.SocketCount(rank) do
			local runeId = sockets[i]
			local rune = runeId and Runes.Get(runeId)
			if rune and Runes.CanSocket(runeId, id) then
				local e = rune.Effect
				if e.Boon then
					boons[e.Boon] = e.BoonRarity or "Rare"
				end
				if e.Damage and (e.VsBelow or e.VsFull) then
					table.insert(m.Conditional, e)
				elseif e.Damage then
					m.Damage *= 1 + e.Damage
				end
				if e.Cooldown then
					m.Cooldown *= math.clamp(1 - e.Cooldown, 0.2, 1)
				end
				if e.Leech then
					m.Leech += e.Leech
				end
				if e.OnHit then
					table.insert(m.OnHit, { Rune = rune.Id, Effect = e })
				end
				if e.OnCast then
					table.insert(m.OnCast, { Rune = rune.Id, Effect = e })
				end
			end
		end
		byAbility[id] = m
		local entry = Codex.Get(id)
		if entry and entry.Heals then
			healRanks += rank
			healCount += 1
		end
	end
	mods[player] = {
		ByAbility = byAbility,
		HealMult = if healCount > 0 then Codex.RankDamage(healRanks / healCount) else 1,
		Boons = boons,
	}
end

local function hasAppliedModel(player: Player): boolean
	for _, owner in heroModels do
		if owner == player then
			return true
		end
	end
	return false
end

local function setRuneBoons(player: Player, hero: any?)
	local boons = getBoons()
	if not boons then
		return
	end
	local m = mods[player]
	if hero and m and next(m.Boons) ~= nil and hasAppliedModel(player) then
		local ok, err = call(boons, "SetLayer", player, RUNE_LAYER, hero.ChampionId, { Boons = m.Boons })
		if not ok and err then
			warn(`[LoadoutService] BoonService.SetLayer failed: {err}`)
		end
	else
		call(boons, "ClearLayer", player, RUNE_LAYER)
	end
end

-- Body -----------------------------------------------------------------------------------------------------------

function LoadoutService.Apply(player: Player, character: Model)
	local hero = heroOf(player)
	if not hero or typeof(character) ~= "Instance" or not character:IsA("Model") then
		return
	end
	ensureHero(hero)
	for slot, id in appliedLoadout(hero) do
		character:SetAttribute(Loadout.Attribute(slot), id)
	end
	heroModels[character] = player
	if not hooked[character] then
		hooked[character] = true
		-- a body that goes away (respawn, leaving a run) stops counting as the hero's
		character.Destroying:Connect(function()
			if heroModels[character] then
				LoadoutService.Clear(character)
			end
		end)
	end
	buildMods(player, hero)
	setRuneBoons(player, hero)
end

function LoadoutService.Clear(character: Model)
	if typeof(character) ~= "Instance" then
		return
	end
	local player = heroModels[character]
	heroModels[character] = nil
	for _, slot in Codex.Slots do
		if character:GetAttribute(Loadout.Attribute(slot)) ~= nil then
			character:SetAttribute(Loadout.Attribute(slot), nil)
		end
	end
	if player and not hasAppliedModel(player) then
		mods[player] = nil
		setRuneBoons(player, nil)
	end
end

-- Re-applies to every body this player has applied (after a change).
local function reapply(player: Player)
	for model, owner in heroModels do
		if owner == player and model.Parent then
			LoadoutService.Apply(player, model)
		end
	end
end

-- Events ---------------------------------------------------------------------------------------------------------

function LoadoutService.Publish(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	ensureHero(hero)
	local unlocked = {}
	for id, entry in hero.Abilities do
		if Codex.Get(id) then
			unlocked[id] = { Rank = if type(entry) == "table" then entry.Rank or 1 else 1 }
		end
	end
	local sockets = {}
	for id in hero.Sockets do
		if Codex.Get(id) then
			sockets[id] = socketsOf(hero, id)
		end
	end
	local loadout = {}
	for _, slot in Codex.Slots do
		loadout[slot] = hero.Loadout[slot]
	end
	local profile = profileOf(player)
	OnlineNet.Fire(player, "Abilities", {
		Loadout = loadout,
		Applied = appliedLoadout(hero),
		Unlocked = unlocked,
		Runes = table.clone(hero.Runes),
		Sockets = sockets,
		Essence = hero.Essence,
		Gold = if profile then profile.Gold else 0,
		Level = hero.Level,
		SlotLevels = table.clone(Codex.SlotLevels),
		Vessel = hero.ChampionId,
	})
end

-- After any change: save, re-apply to the body, tell the client (and other services).
local function changed(player: Player, hero: any, goldChanged: boolean?)
	local ps = getProfile()
	call(ps, "SaveSoon", player)
	reapply(player)
	LoadoutService.Publish(player)
	if goldChanged then
		call(ps, "PublishProfile", player)
		call(ps, "PublishCharacter", player)
		call(getInventory(), "Publish", player)
	end
	LoadoutService.Changed:Fire(player, hero)
end

-- Where -----------------------------------------------------------------------------------------------------------

local shrineCache: { Vector3 } = {}
local shrineCacheAt = -math.huge

local function shrinePositions(): { Vector3 }
	if now() - shrineCacheAt < 20 then
		return shrineCache
	end
	shrineCacheAt = now()
	local out = {}
	local world = workspace:FindFirstChild("World")
	if world then
		for _, d in world:GetDescendants() do
			if (d:IsA("BasePart") or d:IsA("Model")) and (d:GetAttribute("Shrine") ~= nil or string.match(d.Name, "^[Ss]hrine") ~= nil) then
				local ok, pivot = pcall(function()
					return (d :: any):GetPivot().Position
				end)
				if ok then
					table.insert(out, pivot)
				end
			end
		end
	end
	shrineCache = out
	return out
end

local function inSafeZone(player: Player): boolean
	local position = positionOf(player.Character)
	if not position then
		return false
	end
	local ok, safe = call(getWorld(), "InSafeZone", position)
	return ok and safe == true
end

local function nearShrine(player: Player): boolean
	local position = positionOf(player.Character)
	if not position then
		return false
	end
	for _, at in shrinePositions() do
		if (Vector3.new(at.X, 0, at.Z) - Vector3.new(position.X, 0, position.Z)).Magnitude <= SHRINE_RANGE then
			return true
		end
	end
	return false
end

-- Loadout edits: out of the world (not in a match or run), or in a safe zone (a mid-fight swap would dodge slot
-- cooldowns).
local function busyElsewhere(player: Player): boolean
	if inWorld(player) then
		return false
	end
	local ok, membership = call(getTeams(), "Get", player)
	return (ok and membership ~= nil) or player:GetAttribute("InTrial") == true
end

local function canEditLoadout(player: Player): (boolean, string?)
	if IS_STUDIO or (not inWorld(player) and not busyElsewhere(player)) or (inWorld(player) and inSafeZone(player)) then
		return true, nil
	end
	return false, "Change abilities in a town."
end

-- The Oracle's services (ranks, runes, buying): in a safe zone.
local function canUseOracle(player: Player): (boolean, string?)
	if IS_STUDIO or (inWorld(player) and inSafeZone(player)) then
		return true, nil
	end
	return false, "Visit the Oracle in Helios' Rest to do that."
end

local function canChangeVessel(player: Player): (boolean, string?)
	if busyElsewhere(player) then
		return false, "Leave your match first." -- never mid-match or mid-run (Studio included)
	end
	if IS_STUDIO or (inWorld(player) and (nearShrine(player) or inSafeZone(player))) then
		return true, nil
	end
	return false, "Change Vessel at the shrine of Helios' Rest."
end

-- Spending -------------------------------------------------------------------------------------------------------

local function canAfford(player: Player, hero: any, cost: { Gold: number, Essence: number }): boolean
	local profile = profileOf(player)
	return profile ~= nil and (profile.Gold or 0) >= cost.Gold and (hero.Essence or 0) >= cost.Essence
end

local function spend(player: Player, hero: any, cost: { Gold: number, Essence: number })
	local profile = profileOf(player)
	profile.Gold -= cost.Gold
	hero.Essence -= cost.Essence
end

-- Actions --------------------------------------------------------------------------------------------------------

local REASON_TEXT = {
	Unknown = "Unknown ability.",
	BadSlot = "Unknown slot.",
	WrongGroup = "That ability doesn't fit that slot.",
	SlotLocked = "That slot unlocks at a higher level.",
	Signature = "That ability needs its own Vessel.",
	Locked = "You haven't unlocked that ability.",
}

function LoadoutService.SetLoadout(player: Player, slot: any, abilityId: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	if not (OnlineNet.IsString(slot, 16) and Codex.SlotGroup(slot)) or not OnlineNet.IsString(abilityId, 64) then
		return false, "Malformed"
	end
	ensureHero(hero)
	local ok, reason = Codex.CanEquip(hero, abilityId, slot)
	if not ok then
		toast(player, REASON_TEXT[reason or ""] or "Can't equip that.", "Warn")
		return false, reason
	end
	local where, why = canEditLoadout(player)
	if not where then
		toast(player, why or "Not here.", "Warn")
		return false, "Where"
	end
	if hero.Loadout[slot] == abilityId then
		return true, nil
	end
	local previous = hero.Loadout[slot]
	for other, id in hero.Loadout do
		if id == abilityId and other ~= slot then
			-- moving it between Q and E: the two swap when the old one fits there
			hero.Loadout[other] = if previous and fitsIgnoringLevel(hero, previous, other) then previous else nil
		end
	end
	hero.Loadout[slot] = abilityId
	changed(player, hero)
	return true, nil
end

function LoadoutService.ClearSlot(player: Player, slot: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	if not (OnlineNet.IsString(slot, 16) and Codex.SlotGroup(slot)) then
		return false, "Malformed"
	end
	local where, why = canEditLoadout(player)
	if not where then
		toast(player, why or "Not here.", "Warn")
		return false, "Where"
	end
	if hero.Loadout[slot] == nil then
		return true, nil
	end
	hero.Loadout[slot] = nil
	changed(player, hero)
	return true, nil
end

-- Respawns the world body where it stands (the next spawn of its world slot is here; WorldService moves it back to
-- the waypoint on the next death as usual).
local function respawnInPlace(player: Player)
	local character = player.Character
	local root = rootOf(character)
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local ok, membership = call(getTeams(), "Get", player)
	if not (root and humanoid and ok and type(membership) == "table" and membership.TeamId == "World") then
		return
	end
	local height = humanoid.HipHeight + root.Size.Y / 2
	local floor = root.Position - Vector3.new(0, height, 0)
	call(getSpawns(), "SetWorldSpawn", membership.Slot, floor, root.CFrame.LookVector)
	task.spawn(function()
		if player.Parent and inWorld(player) then
			player:LoadCharacter()
		end
	end)
end

function LoadoutService.ChangeVessel(player: Player, championId: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	if not (OnlineNet.IsString(championId, 40) and championPlayable(championId)) then
		toast(player, "Unknown Vessel.", "Warn")
		return false, "Unknown"
	end
	if hero.ChampionId == championId then
		return true, nil
	end
	local where, why = canChangeVessel(player)
	if not where then
		toast(player, why or "Not here.", "Warn")
		return false, "Where"
	end
	hero.ChampionId = championId
	ensureHero(hero) -- unlocks the new Vessel's signatures, unequips the old one's
	player:SetAttribute("ChampionId", championId)
	local ps = getProfile()
	call(ps, "RefreshAttributes", player)
	call(ps, "PublishProfile", player)
	call(ps, "PublishCharacter", player)
	local character = player.Character
	if inWorld(player) and character and CombatService.IsAlive(character) then
		respawnInPlace(player)
	elseif not inWorld(player) then
		call(getCharacters(), "RefreshLobbyLook", player)
	end
	changed(player, hero)
	local def = ChampionDefinitions[championId] :: any
	toast(player, `You now walk in the Vessel of {def.DisplayName or championId}.`, "Info")
	return true, nil
end

function LoadoutService.RankUp(player: Player, abilityId: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	if not OnlineNet.IsString(abilityId, 64) or not Codex.Get(abilityId) then
		return false, "Malformed"
	end
	ensureHero(hero)
	if not hero.Abilities[abilityId] then
		toast(player, REASON_TEXT.Locked, "Warn")
		return false, "Locked"
	end
	local rank = rankOf(hero, abilityId)
	local cost = Codex.RankCost(abilityId, rank)
	if not cost then
		toast(player, "That ability is at its highest rank.", "Warn")
		return false, "MaxRank"
	end
	local needLevel = Codex.RankUnlockLevel(rank + 1)
	if (hero.Level or 1) < needLevel then
		toast(player, `Rank {rank + 1} unlocks at level {needLevel}.`, "Warn")
		return false, "RankLevel"
	end
	local where, why = canUseOracle(player)
	if not where then
		toast(player, why or "Not here.", "Warn")
		return false, "Where"
	end
	if not canAfford(player, hero, cost) then
		toast(player, `Rank {rank + 1} needs {cost.Gold} gold and {cost.Essence} Essence.`, "Warn")
		return false, "Cost"
	end
	spend(player, hero, cost)
	hero.Abilities[abilityId] = { Rank = rank + 1 }
	changed(player, hero, true)
	toast(player, `{displayName(abilityId)} rose to rank {rank + 1}.`, "Level")
	return true, nil
end

function LoadoutService.Socket(player: Player, abilityId: any, socketIndex: any, runeId: any?): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	if not (OnlineNet.IsString(abilityId, 64) and Codex.Get(abilityId)) or not OnlineNet.IsInt(socketIndex, 1, Codex.MaxSockets) then
		return false, "Malformed"
	end
	if runeId ~= nil and not OnlineNet.IsString(runeId, 64) then
		return false, "Malformed"
	end
	ensureHero(hero)
	if not hero.Abilities[abilityId] then
		toast(player, REASON_TEXT.Locked, "Warn")
		return false, "Locked"
	end
	if socketIndex > Codex.SocketCount(rankOf(hero, abilityId)) then
		toast(player, "The second socket opens at rank 5.", "Warn")
		return false, "SocketLocked"
	end
	if runeId ~= nil then
		local ok = Runes.CanSocket(runeId, abilityId)
		if not ok then
			toast(player, "That rune doesn't fit that ability.", "Warn")
			return false, "WrongRune"
		end
		if (hero.Runes[runeId] or 0) < 1 then
			toast(player, "You have none of that rune.", "Warn")
			return false, "NoRune"
		end
	end
	local where, why = canUseOracle(player)
	if not where then
		toast(player, why or "Not here.", "Warn")
		return false, "Where"
	end
	local pair = socketsOf(hero, abilityId)
	local old = pair[socketIndex]
	if old == (runeId or false) then
		return true, nil
	end
	if old then
		hero.Runes[old] = math.min((hero.Runes[old] or 0) + 1, MAX_RUNE_STACK) -- back on the stack
	end
	if runeId ~= nil then
		hero.Runes[runeId] -= 1
		if hero.Runes[runeId] <= 0 then
			hero.Runes[runeId] = nil
		end
	end
	pair[socketIndex] = runeId or false
	hero.Sockets[abilityId] = if pair[1] or pair[2] then pair else nil
	changed(player, hero)
	return true, nil
end

function LoadoutService.BuyAbility(player: Player, abilityId: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	local entry = OnlineNet.IsString(abilityId, 64) and Codex.Get(abilityId)
	if not entry then
		return false, "Malformed"
	end
	ensureHero(hero)
	if hero.Abilities[abilityId] then
		toast(player, "You already know that ability.", "Info")
		return false, "Owned"
	end
	local cost = entry.OracleCost
	if not cost then
		toast(player, "The Oracle can't teach that one.", "Warn")
		return false, "NotForSale"
	end
	local where, why = canUseOracle(player)
	if not where then
		toast(player, why or "Not here.", "Warn")
		return false, "Where"
	end
	if not canAfford(player, hero, cost) then
		toast(player, `{entry.Name} costs {cost.Gold} gold and {cost.Essence} Essence.`, "Warn")
		return false, "Cost"
	end
	spend(player, hero, cost)
	hero.Abilities[abilityId] = { Rank = 1 }
	changed(player, hero, true)
	toast(player, `The Oracle teaches you {entry.Name}.`, "Loot")
	return true, nil
end

-- Drops ----------------------------------------------------------------------------------------------------------

local function pickWeighted(list: { any }, weightOf: (any) -> number): any?
	local total = 0
	for _, item in list do
		total += math.max(weightOf(item), 0)
	end
	if total <= 0 then
		return nil
	end
	local roll = rng:NextNumber() * total
	for _, item in list do
		roll -= math.max(weightOf(item), 0)
		if roll <= 0 then
			return item
		end
	end
	return list[#list]
end

local function rollEcho(hero: any, boss: boolean): string?
	local candidates = {}
	for _, entry in Codex.All() do
		if not entry.Signature and not entry.Legacy then
			table.insert(candidates, entry)
		end
	end
	local picked = pickWeighted(candidates, function(entry)
		local w = if entry.Tier == 3 then (if boss then 0.8 else 0.15) elseif entry.Tier == 2 then 0.8 else 1
		if hero and hero.Abilities and not hero.Abilities[entry.Id] then
			w *= 3 -- new abilities first
		end
		return w
	end)
	return picked and picked.Id
end

local RUNE_RARITY_WEIGHT = { Common = 60, Rare = 30, Epic = 10 }

local function rollRune(hero: any): string?
	local all = Runes.All()
	if rng:NextNumber() < SIGNATURE_RUNE_SHARE then
		local signatures = {}
		for _, rune in all do
			if rune.Kind == "Signature" then
				table.insert(signatures, rune)
			end
		end
		local picked = pickWeighted(signatures, function(rune)
			return if hero and hero.Abilities and hero.Abilities[rune.Ability] then 3 else 1
		end)
		if picked then
			return picked.Id
		end
	end
	local generic = Runes.Generic()
	local counts: { [string]: number } = {}
	for _, rune in generic do
		counts[rune.Rarity] = (counts[rune.Rarity] or 0) + 1
	end
	local picked = pickWeighted(generic, function(rune)
		return (RUNE_RARITY_WEIGHT[rune.Rarity] or 10) / math.max(counts[rune.Rarity] or 1, 1)
	end)
	return picked and picked.Id
end

function LoadoutService.RollDrops(player: Player, info: any): { any }
	local out = {}
	if type(info) ~= "table" or info.Summoned then
		return out
	end
	local hero = heroOf(player)
	if not hero then
		return out
	end
	local echoes, runes = 0, 0
	if info.Boss then
		echoes, runes = 1, BOSS_RUNES
	elseif info.Elite then
		echoes = if rng:NextNumber() < ELITE_ECHO then 1 else 0
		runes = if rng:NextNumber() < ELITE_RUNE then 1 else 0
	else
		runes = if rng:NextNumber() < NORMAL_RUNE then 1 else 0
	end
	for _ = 1, echoes do
		local id = rollEcho(hero, info.Boss == true)
		if id then
			table.insert(out, { Kind = "Echo", AbilityId = id })
		end
	end
	for _ = 1, runes do
		local id = rollRune(hero)
		if id then
			table.insert(out, { Kind = "Rune", RuneId = id, Count = 1 })
		end
	end
	return out
end

function LoadoutService.Grant(player: Player, kind: any, data: any): boolean
	local hero = heroOf(player)
	if not hero or type(data) ~= "table" then
		return false
	end
	ensureHero(hero)
	if kind == "Echo" then
		local entry = Codex.Get(data.AbilityId)
		if not entry then
			return false
		end
		if Codex.IsUnlocked(hero, entry.Id) then
			local essence = Codex.EchoEssence(entry.Id)
			hero.Essence = math.min(hero.Essence + essence, MAX_ESSENCE)
			toast(player, `Echo of {entry.Name}: you know it already. +{essence} Essence.`, "Loot")
		else
			hero.Abilities[entry.Id] = { Rank = 1 }
			toast(player, `Echo of {entry.Name}: a new ability unlocked!`, "Loot")
		end
		changed(player, hero, true)
		return true
	elseif kind == "Rune" then
		local rune = Runes.Get(data.RuneId)
		if not rune then
			return false
		end
		local count = if type(data.Count) == "number" and data.Count >= 1 then math.floor(data.Count) else 1
		hero.Runes[rune.Id] = math.min((hero.Runes[rune.Id] or 0) + count, MAX_RUNE_STACK)
		toast(player, `{rune.Name}{if count > 1 then ` x{count}` else ""} picked up.`, "Loot")
		changed(player, hero)
		return true
	end
	return false
end

function LoadoutService.RollEcho(player: Player, boss: boolean?): string?
	return rollEcho(heroOf(player), boss == true)
end

function LoadoutService.RollRune(player: Player): string?
	return rollRune(heroOf(player))
end

function LoadoutService.GrantEcho(player: Player, abilityId: any): boolean
	local id = if type(abilityId) == "string" then abilityId else rollEcho(heroOf(player), true)
	return id ~= nil and LoadoutService.Grant(player, "Echo", { AbilityId = id })
end

function LoadoutService.GrantRune(player: Player, runeId: any, count: any?): boolean
	return LoadoutService.Grant(player, "Rune", { RuneId = runeId, Count = count })
end

function LoadoutService.AddEssence(player: Player, amount: any): boolean
	local hero = heroOf(player)
	if not hero or not OnlineNet.IsNumber(amount, 0) then
		return false
	end
	ensureHero(hero)
	local n = math.floor(amount)
	if n <= 0 then
		return true
	end
	hero.Essence = math.min(hero.Essence + n, MAX_ESSENCE)
	changed(player, hero, true)
	return true
end

-- Combat hooks ---------------------------------------------------------------------------------------------------

local function abilityModsOf(source: Model?, abilityId: string?): (Player?, AbilityMods?)
	if source == nil or abilityId == nil then
		return nil, nil
	end
	local player = heroModels[source]
	local m = player and mods[player]
	return player, m and m.ByAbility[abilityId]
end

local function filterDamage(target: Model, amount: number, source: Model?, abilityId: string?): number
	if amount <= 0 or source == nil or source == target or next(heroModels) == nil then
		return amount
	end
	local player = heroModels[source]
	if not player then
		return amount
	end
	local mult = 1
	local _, entry = abilityModsOf(source, abilityId)
	if entry then
		mult *= entry.Damage
		if #entry.Conditional > 0 then
			local health = target:GetAttribute("Health") or 0
			local maxHealth = math.max(target:GetAttribute("MaxHealth") or 1, 1)
			for _, e in entry.Conditional do
				if (e.VsBelow and health / maxHealth < e.VsBelow) or (e.VsFull and health >= maxHealth) then
					mult *= 1 + e.Damage
				end
			end
		end
	end
	local sunder = sundered[target]
	if sunder then
		if sunder.Until > now() then
			mult *= 1 + sunder.Amp
		else
			sundered[target] = nil
		end
	end
	return amount * mult
end

local function filterCooldown(model: Model, slot: string, duration: number): number
	if next(heroModels) == nil then
		return duration
	end
	local player = heroModels[model]
	if not player then
		return duration
	end
	local _, entry = abilityModsOf(model, Loadout.AbilityId(model, slot))
	return if entry then duration * entry.Cooldown else duration
end

local function heal(source: Model, target: Model, amount: number)
	if amount <= 0 then
		return
	end
	healGuard = true
	pcall(CombatService.Heal, source, target, amount)
	healGuard = false
end

local function enemiesNear(source: Model, position: Vector3, radius: number, exclude: Model?): { Model }
	local found = {}
	for model, combatant in CombatService.GetCombatants() do
		if model ~= exclude and combatant.Alive and model.Parent and model:GetAttribute("Objective") ~= true
			and CombatService.CanAffect(source, model, "Enemies")
		then
			local d = (Vector3.new(combatant.Root.Position.X, 0, combatant.Root.Position.Z) - Vector3.new(position.X, 0, position.Z)).Magnitude
			if d <= radius then
				table.insert(found, { Model = model, Distance = d })
			end
		end
	end
	table.sort(found, function(a, b)
		return a.Distance < b.Distance
	end)
	local out = {}
	for _, f in found do
		table.insert(out, f.Model)
	end
	return out
end

local function ready(player: Player, key: string, cooldown: number): boolean
	local list = procReady[player]
	if not list then
		list = {}
		procReady[player] = list
	end
	local t = now()
	if t < (list[key] or 0) then
		return false
	end
	list[key] = t + cooldown
	return true
end

local function runOnHit(player: Player, source: Model, target: Model, amount: number, hit: { Rune: string, Effect: any })
	local e = hit.Effect
	local position = positionOf(target) or positionOf(source) or Vector3.zero
	local procId = "Rune_" .. hit.Rune
	if e.OnHit == "Burn" then
		if CombatService.IsAlive(target) then
			CombatService.Burn(source, target, math.max(math.floor(amount * (e.Fraction or 0.15) + 0.5), 1), e.Ticks or 3, procId)
			fireCombat("RuneProc", { Rune = hit.Rune, Source = source, Position = position, Targets = { target } })
		end
	elseif e.OnHit == "Chill" then
		local duration = e.Duration or 1.5
		if CombatService.IsAlive(target) and CombatService.ApplyStatus(source, target, "Slowed", duration) then
			CharacterStateService.BeginSlow(target, duration, math.clamp(1 - (e.Slow or 0.3), 0.1, 1))
			fireCombat("RuneProc", { Rune = hit.Rune, Source = source, Position = position, Targets = { target } })
		end
	elseif e.OnHit == "Chain" then
		if ready(player, procId, e.Cooldown or 0.5) then
			local targets = enemiesNear(source, position, e.Range or 12, target)
			local hits = {}
			for i = 1, math.min(e.Bounces or 2, #targets) do
				table.insert(hits, targets[i])
				CombatService.ApplyDamage({
					Target = targets[i],
					Source = source,
					Amount = amount * (e.Fraction or 0.35),
					AbilityId = procId,
					DamageType = "Magic",
				})
			end
			if #hits > 0 then
				fireCombat("RuneProc", { Rune = hit.Rune, Source = source, Position = position, Targets = hits })
			end
		end
	elseif e.OnHit == "Shield" then
		if CombatService.IsAlive(source) and ready(player, procId, e.Cooldown or 1) then
			local value = math.min(amount * (e.Fraction or 0.12), e.Cap or 25)
			if value >= 1 then
				CombatService.AddShield(source, value, e.Duration or 3, source)
				fireCombat("RuneProc", { Rune = hit.Rune, Source = source, Position = positionOf(source) or position, Targets = { source } })
			end
		end
	elseif e.OnHit == "Sunder" then
		local current = sundered[target]
		local amp = math.max(e.Amp or 0.08, if current and current.Until > now() then current.Amp else 0)
		local fresh = current == nil or current.Until <= now()
		sundered[target] = { Until = now() + (e.Duration or 3), Amp = amp }
		if fresh then
			fireCombat("RuneProc", { Rune = hit.Rune, Source = source, Position = position, Targets = { target } })
		end
	end
end

local function onDamaged(target: Model, amount: number, source: Model?, abilityId: string?)
	if procDepth > 0 or source == nil or amount <= 0 or abilityId == nil or next(heroModels) == nil then
		return
	end
	local player, entry = abilityModsOf(source, abilityId)
	if not player or not entry or source == target then
		return
	end
	local src = source :: Model
	if not CombatService.CanAffect(src, target, "Enemies") then
		return
	end
	procDepth += 1
	local ok, err = pcall(function()
		if entry.Leech > 0 and CombatService.IsAlive(src) then
			heal(src, src, amount * entry.Leech)
		end
		for _, hit in entry.OnHit do
			runOnHit(player :: Player, src, target, amount, hit)
		end
	end)
	procDepth -= 1
	if not ok then
		warn(`[LoadoutService] rune proc failed: {err}`)
	end
end

-- Healing done by a hero: x the mean rank multiplier of its equipped healing abilities (the extra lands as a second
-- heal, guarded so it doesn't feed itself).
local function onStat(source: Model, statName: string, amount: number, target: Model?)
	if statName ~= "Healing" or healGuard or amount <= 0 or target == nil or next(heroModels) == nil then
		return
	end
	local player = heroModels[source]
	local m = player and mods[player]
	if not m or m.HealMult <= 1 then
		return
	end
	heal(source, target, amount * (m.HealMult - 1))
end

local function onCast(context: any)
	local model = context.Caster
	local player = model and heroModels[model]
	if not player or context.Slot == "Forced" then
		return
	end
	local definition = context.Definition
	local _, entry = abilityModsOf(model, definition and definition.Id)
	if not entry or #entry.OnCast == 0 then
		return
	end
	for _, cast in entry.OnCast do
		local e = cast.Effect
		if e.OnCast == "Refund" then
			if not definition.EndOnRecast and not definition.Charges and rng:NextNumber() < (e.Chance or 0.15) then
				local slot = context.Slot
				task.defer(function()
					if model.Parent and CombatService.IsAlive(model) then
						CooldownService.Reset(model, slot, context.Player)
						fireCombat("RuneProc", { Rune = cast.Rune, Source = model, Position = positionOf(model) or Vector3.zero, Targets = { model } })
					end
				end)
			end
		elseif e.OnCast == "Haste" then
			if CombatService.IsAlive(model) then
				local duration = e.Duration or 2
				CharacterStateService.BeginHaste(model, duration, e.Multiplier or 1.15)
				fireCombat("Hasted", { Target = model, AbilityId = definition.Id, Duration = duration })
			end
		end
	end
end

-- Actions wiring -------------------------------------------------------------------------------------------------

local function debugUnlockAll(player: Player)
	if not IS_STUDIO then
		return
	end
	local hero = heroOf(player)
	if not hero then
		return
	end
	ensureHero(hero)
	for _, entry in Codex.All() do
		if not hero.Abilities[entry.Id] then
			hero.Abilities[entry.Id] = { Rank = 1 }
		end
	end
	hero.Essence = math.min(hero.Essence + 2000, MAX_ESSENCE)
	local profile = profileOf(player)
	if profile then
		profile.Gold = (profile.Gold or 0) + 20000
	end
	changed(player, hero, true)
	toast(player, "Debug: every ability unlocked, +2000 Essence, +20000 gold.", "Info")
end

local function debugGiveRunes(player: Player, count: any)
	if not IS_STUDIO then
		return
	end
	local hero = heroOf(player)
	if not hero then
		return
	end
	ensureHero(hero)
	local n = if OnlineNet.IsInt(count, 1, 99) then count else 3
	for _, rune in Runes.All() do
		hero.Runes[rune.Id] = math.min((hero.Runes[rune.Id] or 0) + n, MAX_RUNE_STACK)
	end
	changed(player, hero)
	toast(player, `Debug: +{n} of every rune.`, "Info")
end

local function onCharacterReady(player: Player, character: Model)
	if inWorld(player) then
		LoadoutService.Apply(player, character)
	end
end

local function watchPlayer(player: Player)
	player:GetAttributeChangedSignal("InWorld"):Connect(function()
		if not inWorld(player) then
			for model, owner in heroModels do
				if owner == player then
					LoadoutService.Clear(model)
				end
			end
		end
	end)
	player:GetAttributeChangedSignal("OnlineLevel"):Connect(function()
		reapply(player)
		LoadoutService.Publish(player)
	end)
end

function LoadoutService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()

	table.insert(CombatService.DamageFilters, filterDamage)
	table.insert(CombatService.DamagedListeners, onDamaged)
	table.insert(CombatService.StatListeners, onStat)
	local filters = (CooldownService :: any).DurationFilters
	if type(filters) == "table" then
		table.insert(filters, filterCooldown)
	end
	local abilities = getAbilities()
	if abilities and type(abilities.CastListeners) == "table" then
		table.insert(abilities.CastListeners, onCast)
	else
		warn("[LoadoutService] AbilityService.CastListeners unavailable; OnCast runes are off.")
	end
	local characters = getCharacters()
	if characters and type(characters.MatchCharacterReady) == "table" then
		characters.MatchCharacterReady:Connect(onCharacterReady)
	end
	local ps = getProfile()
	if ps then
		for _, signalName in { "Loaded", "ActiveChanged" } do
			local signal = ps[signalName]
			if type(signal) == "table" and type(signal.Connect) == "function" then
				signal:Connect(function(player: Player)
					local hero = heroOf(player)
					if hero then
						ensureHero(hero)
						LoadoutService.Publish(player)
					end
				end)
			end
		end
	end

	local function action(name: string, fn: (Player, ...any) -> ())
		OnlineNet.On(name, fn)
	end
	action("GetState", LoadoutService.Publish)
	action("SetLoadout", function(player, slot, abilityId)
		LoadoutService.SetLoadout(player, slot, abilityId)
	end)
	action("ClearSlot", function(player, slot)
		LoadoutService.ClearSlot(player, slot)
	end)
	action("ChangeVessel", function(player, championId)
		LoadoutService.ChangeVessel(player, championId)
	end)
	action("RankUp", function(player, abilityId)
		LoadoutService.RankUp(player, abilityId)
	end)
	action("Socket", function(player, abilityId, socketIndex, runeId)
		LoadoutService.Socket(player, abilityId, socketIndex, runeId)
	end)
	action("BuyAbility", function(player, abilityId)
		LoadoutService.BuyAbility(player, abilityId)
	end)
	action("DebugUnlockAll", debugUnlockAll)
	action("DebugGiveRunes", debugGiveRunes)

	Players.PlayerAdded:Connect(watchPlayer)
	Players.PlayerAdded:Connect(function(player)
		player.CharacterRemoving:Connect(function(character)
			if heroModels[character] then
				LoadoutService.Clear(character)
			end
		end)
	end)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
		player.CharacterRemoving:Connect(function(character)
			if heroModels[character] then
				LoadoutService.Clear(character)
			end
		end)
		local character = player.Character
		if character and inWorld(player) then
			LoadoutService.Apply(player, character)
		end
	end
	Players.PlayerRemoving:Connect(function(player)
		for model, owner in heroModels do
			if owner == player then
				heroModels[model] = nil
			end
		end
		mods[player] = nil
		procReady[player] = nil
	end)
end

return LoadoutService
