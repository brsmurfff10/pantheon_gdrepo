-- Pantheon Online mounts (roblox/ONLINE.md "Mounts and Companions", project 4; first built in "Wave 3", stream E).
-- Definitions: Shared/Online/Mounts. Companions are Services/Online/PetService (it shares the stable data and the
-- drop rolls through this service).
--
-- Owned mounts live on the hero (ProfileService.Active; Version 3): Hero.Mounts = { [mountId] = true }, Hero.Mount =
-- the default mount (the one X summons), Hero.Stable.FavMounts = { [mountId] = true } (favourites: "summon random
-- favourite"). Hero.Stable is shared with PetService (opaque to ProfileService; each service sanitizes its own keys).
--
-- Riding. OnlineAction "Mount" (key X) toggles: on foot it starts a Mounts.CastTime (1.5 s) summon cast
-- (CharacterStateService.BeginCast with move multiplier 0: the hero stands still; player attribute MountCast = the
-- server time it ends, for every client's cast bar and swirl), allowed only in the open world: InWorld, not in an
-- Online dungeon run (InOnlineRun), the raid (InRaid), a house or guild hall (InHouse), a duel (Dueling) or under a
-- town building's roof; alive, with a mount owned and out of combat (no damage dealt or taken for Mounts.CombatLock =
-- 5 s). Damage, a cancel (C / X again) or any other cast interrupts it. When it completes: player attributes Mounted =
-- true, MountId, MountSeatHeight, and CharacterStateService.SetMountMultiplier(character, (1 + def.Speed) x the
-- companion's Swift bonus): the speed goes into the MoveSpeed attribute that the client's MovementController and
-- MovementValidationService both read, so riding never rubber-bands (MovementValidation's SpeedDropGrace covers the
-- dismount).
-- Dismount (Mounted = false, MountId = nil, multiplier back to the companion bonus) on: X again, taking damage,
-- casting any ability or attack (AbilityService.CastListeners and the Status_Casting attribute), leaving the world /
-- entering a dungeon, the raid, a house or a duel (the attributes above), walking under a town building's roof (a
-- 0.4 s up-ray against parts named *Roof under Workspace.World), death / respawn, and interacting (OnlineAction Talk,
-- OpenGate, EnterDungeon, OpenStash, UseWaypoint).
--
-- Getting mounts (Mounts.Defs Unlock): "Vendor" BuyMount(mountId) (within Npcs.ShopRange of that vendor's NPC, anywhere
-- in Studio; gold through InventoryService.SpendGold; Unlock.Level), "Shop" BuyMount(mountId) for Ambrosia
-- (CosmeticService.SpendAmbrosia; no developer product of its own), "Quest" when QuestService.Completed fires for the
-- quest (story quests too), "Achievement" from AchievementService rewards, "Patron" (Hero.Patrons has that champion)
-- and "Paragon" (ParagonService.Level) checked on load and every 8 s, "Drop" from MountService.RollDrop(player,
-- source): WorldEventService ("Event" and "WorldBoss:<zoneId>"), RaidService boss chests ("Raid:<bossKey>"),
-- RareSpawnService ("Rare:<zoneId>"). Quest / achievement / patron / paragon mounts are also granted at load for
-- heroes who earned them earlier.
--
-- API:
--   MountService.Grant(player, mountId, source?) -> boolean   adds it to the stable (false: unknown or already owned)
--   MountService.Owns(player, mountId) -> boolean
--   MountService.RollDrop(player, source, chanceMult?) -> mountId?   rolls every "Drop" mount of that source the hero
--                                                         doesn't own, then PetService.RollDrop (companions)
--   MountService.RollEventDrop(player, chanceMult?, event?) -> mountId?   world events: "Event", plus "WorldBoss:<zone>"
--                                                         when the event is a world boss
--   MountService.SetPetSpeed(player, bonus)   the companion's Swift bonus (0 = none), folded into the speed factor
--   MountService.Dismount(player, reason?)   MountService.IsMounted(player) -> boolean
--   MountService.CanRideHere(player) -> (boolean, reason?)
--   MountService.Publish(player)             MountService.Start()
-- OnlineAction handled: Mount() (toggle), MountRandom() (a random favourite), Dismount(), SetMount(mountId),
--   FavMount(mountId, on), BuyMount(mountId), GetState / GetMounts.
--   Studio only: DebugGrantMount(mountId | "all" | nil), DebugMountNow(mountId?).
-- OnlineEvent fired: "Mounts" { Owned = { mountId }, Mount = mountId | false, Favs = { mountId } } on load and every
--   change; "MountGranted" { Id, Source } (a new mount: the client's fanfare); "Toast".
-- Player attributes: Mounted (bool), MountId (string?), MountSeatHeight (number?: Mounts.SeatHeight, read by
--   HeroAnimator's ride pose), MountCast (number?: server time the summon completes).
-- Debug (TrainingService.RegisterDebugCommand): GiveMount(playerName?, mountId | "all"), MountTest(playerName?,
--   mountId?) (grants and mounts it now, no cast; returns the MoveSpeed), GrantMount / MountNow (older names).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Mounts = require(ReplicatedStorage.Shared.Online.Mounts)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getQuestService = OnlineNet.Lazy("Online/QuestService")
local getNpcService = OnlineNet.Lazy("Online/NpcService")
local getAchievementService = OnlineNet.Lazy("Online/AchievementService")
local getCosmeticService = OnlineNet.Lazy("Online/CosmeticService")
local getParagonService = OnlineNet.Lazy("Online/ParagonService")
local getPetService = OnlineNet.Lazy("Online/PetService")
local getCombatService = OnlineNet.Lazy("CombatService")
local getCharacterStateService = OnlineNet.Lazy("CharacterStateService")
local getAbilityService = OnlineNet.Lazy("AbilityService")
local getTrainingService = OnlineNet.Lazy("TrainingService")

local MountService = {}

local INTERACT_ACTIONS = { "Talk", "OpenGate", "EnterDungeon", "OpenStash", "UseWaypoint" }
local BLOCKING_ATTRIBUTES = {
	InOnlineRun = "Mounts can't be summoned in dungeons.",
	InRaid = "Mounts can't be summoned in the raid.",
	InHouse = "Mounts stay outside. Leave them at the door.",
	Dueling = "No mounts in a duel.",
}
local ROOF_CHECK = 0.4
local ROOF_RAY = 40
local EARNED_POLL = 8

type Cast = { Token: number, Model: Model, Id: string }

local started = false
local lastCombat: { [Player]: number } = {}
local casting: { [Player]: Cast } = {}
local ridingModel: { [Player]: Model } = {}
local petSpeed: { [Player]: number } = {}

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function call(module: any, name: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil
	end
	return pcall(module[name], ...)
end

local function heroOf(player: Player): any
	local profiles = getProfileService()
	if not profiles then
		return nil
	end
	local ok, hero = pcall(profiles.Active, player)
	if not ok or type(hero) ~= "table" then
		return nil
	end
	if type(hero.Mounts) ~= "table" then
		hero.Mounts = {}
	end
	if type(hero.Stable) ~= "table" then
		hero.Stable = {}
	end
	if type(hero.Stable.FavMounts) ~= "table" then
		hero.Stable.FavMounts = {}
	end
	return hero
end

local function markDirty(player: Player, soon: boolean?)
	local profiles = getProfileService()
	if profiles then
		pcall(profiles.MarkDirty, player)
		if soon and type(profiles.SaveSoon) == "function" then
			pcall(profiles.SaveSoon, player)
		end
	end
end

local function aliveCharacter(player: Player): Model?
	local character = player.Character
	if not character or not character.Parent then
		return nil
	end
	local combat = getCombatService()
	if combat and type(combat.IsAlive) == "function" then
		local ok, alive = pcall(combat.IsAlive, character)
		if ok and not alive then
			return nil
		end
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health <= 0 then
		return nil
	end
	return character
end

local function ownedList(hero: any): { string }
	local out = {}
	for _, def in Mounts.List() do
		if hero.Mounts[def.Id] then
			table.insert(out, def.Id)
		end
	end
	return out
end

local function favList(hero: any): { string }
	local out = {}
	for _, def in Mounts.List() do
		if hero.Mounts[def.Id] and hero.Stable.FavMounts[def.Id] == true then
			table.insert(out, def.Id)
		end
	end
	return out
end

local function defaultMount(hero: any): string?
	if hero.Mount and hero.Mounts[hero.Mount] and Mounts.Get(hero.Mount) then
		return hero.Mount
	end
	return ownedList(hero)[1]
end

-- The one speed factor this service owns: the mount (while riding) x the companion's Swift bonus.
local function applySpeed(player: Player)
	local states = getCharacterStateService()
	local model = ridingModel[player] or player.Character
	if not model or not model.Parent or not states or type(states.SetMountMultiplier) ~= "function" then
		return
	end
	local mult = 1 + (petSpeed[player] or 0)
	if ridingModel[player] then
		local def = Mounts.Get(player:GetAttribute("MountId"))
		mult *= 1 + (if def then def.Speed else Mounts.Speed)
	end
	pcall(states.SetMountMultiplier, model, mult)
end

function MountService.SetPetSpeed(player: Player, bonus: number)
	bonus = if type(bonus) == "number" and bonus == bonus then math.clamp(bonus, 0, 0.25) else 0
	if math.abs((petSpeed[player] or 0) - bonus) < 1e-4 then
		return
	end
	petSpeed[player] = if bonus > 0 then bonus else nil
	applySpeed(player)
end

function MountService.Publish(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	OnlineNet.Fire(player, "Mounts", { Owned = ownedList(hero), Mount = defaultMount(hero) or false, Favs = favList(hero) })
end

function MountService.Owns(player: Player, mountId: string): boolean
	local hero = heroOf(player)
	return hero ~= nil and hero.Mounts[mountId] == true
end

function MountService.IsMounted(player: Player): boolean
	return player:GetAttribute("Mounted") == true
end

----------------------------------------------------------------------------------------------------
-- Where you may ride
----------------------------------------------------------------------------------------------------

local roofParams = RaycastParams.new()
roofParams.FilterType = Enum.RaycastFilterType.Include
roofParams.IgnoreWater = true

-- Under a town building's roof (houses, shrines, temples, longhouses, towers): parts named *Roof under
-- Workspace.World, except the little lantern and waypoint caps.
local function underRoof(player: Player): boolean
	local world = workspace:FindFirstChild("World")
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not world or not root or not root:IsA("BasePart") then
		return false
	end
	roofParams.FilterDescendantsInstances = { world }
	local origin = root.Position
	for _ = 1, 3 do
		local hit = workspace:Raycast(origin, Vector3.new(0, ROOF_RAY, 0), roofParams)
		if not hit then
			return false
		end
		local name = hit.Instance.Name
		if string.find(name, "Roof", 1, true) and name ~= "LanternRoof" and name ~= "WaypointRoof" then
			return true
		end
		origin = hit.Position + Vector3.new(0, 0.05, 0)
	end
	return false
end

function MountService.CanRideHere(player: Player): (boolean, string?)
	if player:GetAttribute("InWorld") ~= true then
		return false, nil
	end
	for attribute, why in BLOCKING_ATTRIBUTES do
		local value = player:GetAttribute(attribute)
		if value ~= nil and value ~= false then
			return false, why
		end
	end
	if underRoof(player) then
		return false, "Step outside to summon your mount."
	end
	return true, nil
end

----------------------------------------------------------------------------------------------------
-- Riding
----------------------------------------------------------------------------------------------------

local function cancelCast(player: Player, why: string?)
	local cast = casting[player]
	if not cast then
		return
	end
	casting[player] = nil
	player:SetAttribute("MountCast", nil)
	local states = getCharacterStateService()
	if states and cast.Model.Parent then
		-- only our cast: a newer one (an ability) has another token
		local ok, still = pcall(states.IsCasting, cast.Model, cast.Token)
		if ok and still then
			pcall(states.CancelCast, cast.Model)
		end
	end
	if why then
		OnlineNet.Toast(player, why, "Warn")
	end
end

function MountService.Dismount(player: Player, _reason: string?)
	cancelCast(player)
	local model = ridingModel[player]
	ridingModel[player] = nil
	if model and model.Parent then
		local states = getCharacterStateService()
		if states and type(states.SetMountMultiplier) == "function" then
			pcall(states.SetMountMultiplier, model, 1 + (petSpeed[player] or 0))
		end
	end
	if player:GetAttribute("Mounted") ~= false or player:GetAttribute("MountId") ~= nil then
		player:SetAttribute("Mounted", false)
		player:SetAttribute("MountId", nil)
		player:SetAttribute("MountSeatHeight", nil)
	end
end

local function mountNow(player: Player, mountId: string): boolean
	local def = Mounts.Get(mountId)
	local model = aliveCharacter(player)
	if not def or not model then
		return false
	end
	ridingModel[player] = model
	player:SetAttribute("MountId", def.Id)
	player:SetAttribute("MountSeatHeight", Mounts.SeatHeight(def.Id)) -- HeroAnimator / HeroBody raise the rider by it
	player:SetAttribute("Mounted", true)
	applySpeed(player)
	local achievements = getAchievementService()
	if achievements then
		call(achievements, "Progress", player, "MountRides", 1)
	end
	return true
end

local function inCombat(player: Player): boolean
	return os.clock() - (lastCombat[player] or -math.huge) < Mounts.CombatLock
end

local function startCast(player: Player, chosen: string?)
	local ok, why = MountService.CanRideHere(player)
	if not ok then
		if why then
			OnlineNet.Toast(player, why, "Warn")
		end
		return
	end
	local hero = heroOf(player)
	if not hero then
		return
	end
	local mountId = chosen or defaultMount(hero)
	if not mountId then
		OnlineNet.Toast(player, "You don't own a mount yet. The story's first chapter gives you one; open the Stable ([) to see the rest.", "Warn")
		return
	end
	local model = aliveCharacter(player)
	if not model then
		return
	end
	if inCombat(player) then
		OnlineNet.Toast(player, "You can't summon a mount in combat.", "Warn")
		return
	end
	local states = getCharacterStateService()
	if not states then
		return
	end
	local endsAt = model:GetAttribute("Status_Casting")
	if typeof(endsAt) == "number" and endsAt > workspace:GetServerTimeNow() then
		return -- busy casting something else
	end
	local token = states.BeginCast(model, Mounts.CastTime, 0, true)
	local cast: Cast = { Token = token, Model = model, Id = mountId }
	casting[player] = cast
	player:SetAttribute("MountCastId", mountId)
	player:SetAttribute("MountCast", workspace:GetServerTimeNow() + Mounts.CastTime)
	task.delay(Mounts.CastTime, function()
		if casting[player] ~= cast then
			return
		end
		casting[player] = nil
		player:SetAttribute("MountCast", nil)
		if not model.Parent or not states.EndCast(model, token) then
			return
		end
		local stillOk = MountService.CanRideHere(player)
		if stillOk and player.Character == model and not inCombat(player) then
			mountNow(player, mountId)
		end
	end)
end

-- Swapping mounts in place rebuilds the mount model: at most one swap per player every SWAP_COOLDOWN seconds.
local SWAP_COOLDOWN = 0.5
local lastSwap: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any

local function swapThrottled(player: Player): boolean
	local now = os.clock()
	if now - (lastSwap[player] or -math.huge) < SWAP_COOLDOWN then
		return true
	end
	lastSwap[player] = now
	return false
end

local function toggle(player: Player)
	if casting[player] then
		cancelCast(player)
	elseif MountService.IsMounted(player) then
		MountService.Dismount(player, "Toggle")
	else
		startCast(player)
	end
end

local function summonRandom(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	if casting[player] then
		cancelCast(player)
		return
	end
	local pool = favList(hero)
	if #pool == 0 then
		pool = ownedList(hero)
	end
	if #pool == 0 then
		OnlineNet.Toast(player, "You don't own a mount yet.", "Warn")
		return
	end
	local current = player:GetAttribute("MountId")
	if #pool > 1 and current then
		local index = table.find(pool, current)
		if index then
			table.remove(pool, index)
		end
	end
	local pick = pool[math.random(1, #pool)]
	if MountService.IsMounted(player) then
		if swapThrottled(player) then
			return
		end
		mountNow(player, pick) -- swap in place
	else
		startCast(player, pick)
	end
end

----------------------------------------------------------------------------------------------------
-- Stable
----------------------------------------------------------------------------------------------------

local function recountAchievements(player: Player, hero: any)
	local achievements = getAchievementService()
	if achievements then
		call(achievements, "SetMax", player, "MountsOwned", #ownedList(hero))
	end
end

function MountService.Grant(player: Player, mountId: any, source: string?): boolean
	local def = Mounts.Get(mountId)
	local hero = heroOf(player)
	if not def or not hero or hero.Mounts[def.Id] then
		return false
	end
	hero.Mounts[def.Id] = true
	if not hero.Mount or not hero.Mounts[hero.Mount] then
		hero.Mount = def.Id
	end
	markDirty(player, true)
	MountService.Publish(player)
	OnlineNet.Fire(player, "MountGranted", { Id = def.Id, Source = source or "Unknown" })
	recountAchievements(player, hero)
	return true
end

function MountService.RollDrop(player: Player, source: string, chanceMult: number?): string?
	local hero = heroOf(player)
	if not hero or type(source) ~= "string" then
		return nil
	end
	local mult = if type(chanceMult) == "number" and chanceMult == chanceMult then math.max(chanceMult, 0) else 1
	local won: string? = nil
	for _, def in Mounts.List() do
		local unlock = def.Unlock
		if unlock.Kind == "Drop" and unlock.Source == source and not hero.Mounts[def.Id] and math.random() < (unlock.Chance or 0) * mult then
			if MountService.Grant(player, def.Id, "Drop") then
				won = def.Id
				break
			end
		end
	end
	local pets = getPetService()
	if pets then
		call(pets, "RollDrop", player, source, mult)
	end
	return won
end

function MountService.RollEventDrop(player: Player, chanceMult: number?, event: any?): string?
	local won = MountService.RollDrop(player, "Event", chanceMult)
	if type(event) == "table" and (event.Kind == "WorldBoss" or event.Kind == "MythBoss") and type(event.ZoneId) == "string" then
		won = MountService.RollDrop(player, "WorldBoss:" .. event.ZoneId, chanceMult) or won
	end
	return won
end

local function setMount(player: Player, mountId: any)
	local hero = heroOf(player)
	if not hero or not OnlineNet.IsString(mountId, 64) or not hero.Mounts[mountId] or not Mounts.Get(mountId) then
		return
	end
	hero.Mount = mountId
	markDirty(player)
	MountService.Publish(player)
	if MountService.IsMounted(player) and player:GetAttribute("MountId") ~= mountId and not swapThrottled(player) then
		mountNow(player, mountId) -- swap in place
	end
end

local function favMount(player: Player, mountId: any, on: any)
	local hero = heroOf(player)
	if not hero or not OnlineNet.IsString(mountId, 64) or not hero.Mounts[mountId] or not Mounts.Get(mountId) then
		return
	end
	hero.Stable.FavMounts[mountId] = if on == true then true else nil
	markDirty(player)
	MountService.Publish(player)
end

local function vendorNpc(vendorId: string): string?
	local ok, Vendors = pcall(function()
		return require(ReplicatedStorage.Shared.Online.Vendors)
	end)
	local def = ok and type(Vendors) == "table" and Vendors.Defs[vendorId]
	return def and def.Npc or nil
end

local function shopRange(): number
	local ok, Npcs = pcall(function()
		return require(ReplicatedStorage.Shared.Online.Npcs)
	end)
	return if ok and type(Npcs) == "table" and type(Npcs.ShopRange) == "number" then Npcs.ShopRange else 22
end

local function buyMount(player: Player, mountId: any)
	local def = OnlineNet.IsString(mountId, 64) and Mounts.Get(mountId)
	local hero = heroOf(player)
	if not def or not hero then
		return
	end
	local unlock = def.Unlock
	if unlock.Kind ~= "Vendor" and unlock.Kind ~= "Shop" then
		return
	end
	if hero.Mounts[def.Id] then
		OnlineNet.Toast(player, `You already own the {def.Name}.`, "Warn")
		return
	end
	if unlock.Kind == "Shop" then
		local cosmetics = getCosmeticService()
		local ok, paid = call(cosmetics, "SpendAmbrosia", player, unlock.Ambrosia or 0, "Mount:" .. def.Id)
		if ok and paid == true then
			MountService.Grant(player, def.Id, "Shop")
		elseif ok then
			OnlineNet.Toast(player, "Not enough Ambrosia.", "Warn")
		end
		return
	end
	if unlock.Level and (tonumber(hero.Level) or 1) < unlock.Level then
		OnlineNet.Toast(player, `The {def.Name} needs level {unlock.Level}.`, "Warn")
		return
	end
	if not OnlineNet.IsStudio then
		local npcId = vendorNpc(unlock.Vendor)
		local npcs = getNpcService()
		local near = false
		if npcId and npcs and type(npcs.InRange) == "function" then
			local ok, result = pcall(npcs.InRange, player, npcId, shopRange())
			near = ok and result == true
		end
		if not near then
			OnlineNet.Toast(player, "Visit the merchant to buy this mount.", "Warn")
			return
		end
	end
	local inventory = getInventoryService()
	if not inventory or type(inventory.SpendGold) ~= "function" then
		return
	end
	if not inventory.SpendGold(player, unlock.Gold or 0) then
		OnlineNet.Toast(player, "Not enough gold.", "Warn")
		return
	end
	MountService.Grant(player, def.Id, "Vendor")
end

-- Whether the hero has met an unlock that is a standing condition (quests, achievements, patrons, Paragon).
-- Shared with PetService through MountService.Earned.
function MountService.Earned(player: Player, hero: any, unlock: any): boolean
	if type(unlock) ~= "table" or type(hero) ~= "table" then
		return false
	end
	if unlock.Kind == "Quest" then
		local quests = type(hero.Quests) == "table" and type(hero.Quests.Done) == "table" and hero.Quests.Done or {}
		return quests[unlock.Quest] == true
	elseif unlock.Kind == "Achievement" then
		return type(hero.Achievements) == "table" and hero.Achievements[unlock.Achievement] ~= nil
	elseif unlock.Kind == "Patron" then
		if type(hero.Patrons) == "table" then
			for _, championId in hero.Patrons do
				if championId == unlock.Champion then
					return true
				end
			end
		end
		return false
	elseif unlock.Kind == "Paragon" then
		local ok, level = call(getParagonService(), "Level", player)
		return ok and type(level) == "number" and level >= (unlock.Level or math.huge)
	end
	return false
end

local function grantEarned(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	for _, def in Mounts.List() do
		if not hero.Mounts[def.Id] and MountService.Earned(player, hero, def.Unlock) then
			MountService.Grant(player, def.Id, def.Unlock.Kind)
		end
	end
	recountAchievements(player, hero)
end

local function onQuestCompleted(player: Player, questId: string)
	for _, def in Mounts.List() do
		if def.Unlock.Kind == "Quest" and def.Unlock.Quest == questId then
			MountService.Grant(player, def.Id, "Quest")
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Dismount triggers
----------------------------------------------------------------------------------------------------

local function ownerPlayer(model: Model?): Player?
	if typeof(model) ~= "Instance" then
		return nil
	end
	local player = Players:GetPlayerFromCharacter(model)
	if player then
		return player
	end
	local owner = model:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value then
		return Players:GetPlayerFromCharacter(owner.Value)
	end
	return nil
end

local function onDamaged(target: Model, amount: number, source: Model?, abilityId: string?)
	if not (amount and amount > 0) then
		return
	end
	local victim = typeof(target) == "Instance" and Players:GetPlayerFromCharacter(target)
	if victim then
		lastCombat[victim] = os.clock()
		if casting[victim] then
			cancelCast(victim, "Summon interrupted.")
		end
		if MountService.IsMounted(victim) then
			MountService.Dismount(victim, "Damage")
		end
	end
	local attacker = ownerPlayer(source)
	if attacker then
		lastCombat[attacker] = os.clock()
		if abilityId ~= "PetPing" and MountService.IsMounted(attacker) then
			MountService.Dismount(attacker, "Attack")
		end
	end
end

function MountService.InCombat(player: Player): boolean
	return inCombat(player)
end

local function onCast(context: any)
	local caster = type(context) == "table" and context.Caster
	local player = caster and Players:GetPlayerFromCharacter(caster)
	if player and MountService.IsMounted(player) then
		MountService.Dismount(player, "Cast")
	end
end

local function watchCharacter(player: Player, character: Model)
	MountService.Dismount(player, "Respawn")
	task.defer(applySpeed, player) -- the companion's bonus on the new body
	character:GetAttributeChangedSignal("Status_Casting"):Connect(function()
		if character:GetAttribute("Status_Casting") ~= nil and MountService.IsMounted(player) then
			MountService.Dismount(player, "Cast")
		end
	end)
	local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 5)
	if humanoid and humanoid:IsA("Humanoid") then
		humanoid.Died:Connect(function()
			if player.Character == character then
				MountService.Dismount(player, "Died")
			end
		end)
	end
end

local function watchPlayer(player: Player)
	player:SetAttribute("Mounted", false)
	player.CharacterAdded:Connect(function(character)
		watchCharacter(player, character)
	end)
	player.CharacterRemoving:Connect(function()
		MountService.Dismount(player, "Removed")
	end)
	if player.Character then
		task.spawn(watchCharacter, player, player.Character)
	end
	player:GetAttributeChangedSignal("InWorld"):Connect(function()
		if player:GetAttribute("InWorld") ~= true then
			MountService.Dismount(player, "LeftWorld")
		end
	end)
	for attribute in BLOCKING_ATTRIBUTES do
		player:GetAttributeChangedSignal(attribute):Connect(function()
			local value = player:GetAttribute(attribute)
			if value ~= nil and value ~= false then
				MountService.Dismount(player, attribute)
			end
		end)
	end
end

local function roofSweep()
	for player in ridingModel do
		if player.Parent == Players and underRoof(player) then
			MountService.Dismount(player, "Indoors")
			OnlineNet.Toast(player, "You leave your mount at the door.", "Info")
		end
	end
	for player in casting do
		if player.Parent == Players and underRoof(player) then
			cancelCast(player, "Step outside to summon your mount.")
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

local function debugGrant(player: Player, mountId: any): number
	local n = 0
	if mountId == nil or mountId == "all" or mountId == "" then
		for _, def in Mounts.List() do
			if MountService.Grant(player, def.Id, "Debug") then
				n += 1
			end
		end
	elseif MountService.Grant(player, mountId, "Debug") then
		n = 1
	end
	return n
end

local function debugMountNow(player: Player, mountId: any): any
	local hero = heroOf(player)
	if not hero then
		return "no hero"
	end
	if type(mountId) == "string" and Mounts.Get(mountId) then
		MountService.Grant(player, mountId, "Debug")
		hero.Mount = mountId
	end
	local id = defaultMount(hero)
	if not id then
		debugGrant(player, "sand_skiff")
		id = defaultMount(hero)
	end
	if id then
		if MountService.IsMounted(player) then
			MountService.Dismount(player, "Debug")
		end
		mountNow(player, id)
	end
	local character = player.Character
	return `{player:GetAttribute("MountId")} MoveSpeed={character and character:GetAttribute("MoveSpeed")}`
end

local function registerDebugCommands()
	local training = getTrainingService()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	local function target(name: any): Player?
		if typeof(name) == "string" and name ~= "" then
			return Players:FindFirstChild(name) :: Player?
		end
		return Players:GetPlayers()[1]
	end
	local function give(name: any, mountId: any)
		local player = target(name)
		return if player then `granted {debugGrant(player, mountId)}` else "no player"
	end
	training.RegisterDebugCommand("GiveMount", give)
	training.RegisterDebugCommand("GrantMount", give)
	local function test(name: any, mountId: any)
		local player = target(name)
		return if player then debugMountNow(player, mountId) else "no player"
	end
	training.RegisterDebugCommand("MountTest", test)
	training.RegisterDebugCommand("MountNow", test)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function MountService.Start()
	if started then
		return
	end
	started = true

	local combat = getCombatService()
	if combat and type(combat.DamagedListeners) == "table" then
		table.insert(combat.DamagedListeners, onDamaged)
	end
	local abilities = getAbilityService()
	if abilities and type(abilities.CastListeners) == "table" then
		table.insert(abilities.CastListeners, onCast)
	end
	local quests = getQuestService()
	if quests and quests.Completed then
		quests.Completed:Connect(onQuestCompleted)
	end
	local profiles = getProfileService()
	if profiles then
		local function ready(player: Player)
			task.defer(function()
				grantEarned(player)
				MountService.Publish(player)
			end)
		end
		profiles.Loaded:Connect(ready)
		profiles.ActiveChanged:Connect(ready)
	end
	local achievements = getAchievementService()
	if achievements and achievements.Unlocked then
		-- an achievement's mount comes through its Rewards (AchievementService); this catches definitions that name
		-- the achievement only on the mount's side
		achievements.Unlocked:Connect(function(player: Player)
			grantEarned(player)
		end)
	end

	OnlineNet.On("Mount", toggle)
	OnlineNet.On("MountRandom", summonRandom)
	OnlineNet.On("Dismount", function(player)
		MountService.Dismount(player, "Action")
	end)
	OnlineNet.On("SetMount", setMount)
	OnlineNet.On("FavMount", favMount)
	OnlineNet.On("BuyMount", buyMount)
	OnlineNet.On("GetState", MountService.Publish)
	OnlineNet.On("GetMounts", MountService.Publish)
	for _, action in INTERACT_ACTIONS do
		OnlineNet.On(action, function(player)
			if MountService.IsMounted(player) or casting[player] then
				MountService.Dismount(player, "Interact")
			end
		end)
	end
	OnlineNet.On("DebugGrantMount", function(player, mountId)
		if OnlineNet.IsStudio then
			debugGrant(player, mountId)
		end
	end)
	OnlineNet.On("DebugMountNow", function(player, mountId)
		if OnlineNet.IsStudio then
			debugMountNow(player, mountId)
		end
	end)
	if OnlineNet.IsStudio then
		task.defer(registerDebugCommands)
	end

	for _, player in Players:GetPlayers() do
		task.spawn(watchPlayer, player)
	end
	Players.PlayerAdded:Connect(watchPlayer)
	Players.PlayerRemoving:Connect(function(player)
		casting[player] = nil
		ridingModel[player] = nil
		lastCombat[player] = nil
		petSpeed[player] = nil
	end)

	local roofAcc, earnedAcc = 0, 0
	RunService.Heartbeat:Connect(function(dt)
		roofAcc += dt
		earnedAcc += dt
		if roofAcc >= ROOF_CHECK then
			roofAcc = 0
			if next(ridingModel) ~= nil or next(casting) ~= nil then
				local ok, err = pcall(roofSweep)
				if not ok then
					warn(`[MountService] roof check failed: {err}`)
				end
			end
		end
		if earnedAcc >= EARNED_POLL then
			earnedAcc = 0
			-- patron pledges and Paragon levels have no signal here: a cheap poll
			for _, player in Players:GetPlayers() do
				if player:GetAttribute("InWorld") == true then
					task.spawn(grantEarned, player)
				end
			end
		end
	end)
end

return MountService
