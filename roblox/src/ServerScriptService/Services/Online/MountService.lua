-- Pantheon Online mounts (roblox/ONLINE.md "Wave 3: the Living World", stream E). Definitions: Shared/Online/Mounts.
--
-- Owned mounts live on the hero (ProfileService.Active; Version 3): Hero.Mounts = { [mountId] = true }, Hero.Mount =
-- the default mount (the one X summons).
--
-- Riding. OnlineAction "Mount" (key X) toggles: on foot it starts a Mounts.CastTime (1 s) summon cast
-- (CharacterStateService.BeginCast: the hero stands still; player attribute MountCast = the server time it ends, for
-- the client's cast bar and swirl), allowed only InWorld (not in an Online dungeon run), alive, with a mount owned and
-- out of combat (no damage dealt or taken for Mounts.CombatLock = 5 s). Damage, a cancel (C / X again) or any other
-- cast interrupts it. When it completes: player attributes Mounted = true and MountId = the mount, and
-- CharacterStateService.SetMountMultiplier(character, 1 + def.Speed): the speed goes into the MoveSpeed attribute the
-- client's MovementController and MovementValidationService both read, so riding never rubber-bands (its
-- SpeedDropGrace covers the dismount).
-- Dismount (Mounted = false, MountId = nil, multiplier 1) on: X again, taking damage, casting any ability
-- (AbilityService.CastListeners and the Status_Casting attribute), leaving the world / entering a dungeon (InWorld
-- false or InOnlineRun true), death / respawn, and interacting (OnlineAction Talk, OpenGate, EnterDungeon, OpenStash,
-- UseWaypoint).
--
-- Getting mounts: BuyMount(mountId) for Unlock.Kind "Vendor" mounts (within Npcs.ShopRange of that vendor's NPC,
-- anywhere in Studio; gold through InventoryService.SpendGold; Unlock.Level), "Quest" mounts when QuestService.Completed
-- fires for their quest (and at load for heroes who already finished it), "Achievement" mounts from
-- AchievementService rewards (and at load if the achievement is already unlocked), "Event" mounts from
-- MountService.RollEventDrop / Grant (builder D's world events).
--
-- API:
--   MountService.Grant(player, mountId, source?) -> boolean   adds it to the stable (false: unknown or already owned)
--   MountService.Owns(player, mountId) -> boolean
--   MountService.RollEventDrop(player, chanceMult?) -> mountId?   rolls every "Event" mount the hero doesn't own
--                                                             (Unlock.Chance x chanceMult) and grants the first hit
--   MountService.Dismount(player, reason?)   MountService.IsMounted(player) -> boolean
--   MountService.Publish(player)             MountService.Start()
-- OnlineAction handled: Mount() (toggle), Dismount(), SetMount(mountId), BuyMount(mountId), GetState / GetMounts.
--   Studio only: DebugGrantMount(mountId | "all" | nil), DebugMountNow().
-- OnlineEvent fired: "Mounts" { Owned = { mountId }, Mount = mountId | false } on load and every change;
--   "MountGranted" { Id, Source } (a new mount: the client's stable fanfare); "Toast".
-- Player attributes: Mounted (bool), MountId (string?), MountSeatHeight (number?: Mounts.SeatHeight, read by
--   HeroAnimator's ride pose), MountCast (number?: server time the summon completes).
-- Debug (TrainingService.RegisterDebugCommand): GrantMount(playerName?, mountId | "all"), MountNow(playerName?).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Mounts = require(ReplicatedStorage.Shared.Online.Mounts)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getQuestService = OnlineNet.Lazy("Online/QuestService")
local getNpcService = OnlineNet.Lazy("Online/NpcService")
local getAchievementService = OnlineNet.Lazy("Online/AchievementService")
local getCombatService = OnlineNet.Lazy("CombatService")
local getCharacterStateService = OnlineNet.Lazy("CharacterStateService")
local getAbilityService = OnlineNet.Lazy("AbilityService")
local getTrainingService = OnlineNet.Lazy("TrainingService")

local MountService = {}

local INTERACT_ACTIONS = { "Talk", "OpenGate", "EnterDungeon", "OpenStash", "UseWaypoint" }

type Cast = { Token: number, Model: Model, Id: string }

local started = false
local lastCombat: { [Player]: number } = {}
local casting: { [Player]: Cast } = {}
local ridingModel: { [Player]: Model } = {}

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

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

local function defaultMount(hero: any): string?
	if hero.Mount and hero.Mounts[hero.Mount] and Mounts.Get(hero.Mount) then
		return hero.Mount
	end
	return ownedList(hero)[1]
end

local function setMultiplier(model: Model?, multiplier: number)
	local states = getCharacterStateService()
	if model and model.Parent and states and type(states.SetMountMultiplier) == "function" then
		pcall(states.SetMountMultiplier, model, multiplier)
	end
end

function MountService.Publish(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	OnlineNet.Fire(player, "Mounts", { Owned = ownedList(hero), Mount = defaultMount(hero) or false })
end

function MountService.Owns(player: Player, mountId: string): boolean
	local hero = heroOf(player)
	return hero ~= nil and hero.Mounts[mountId] == true
end

function MountService.IsMounted(player: Player): boolean
	return player:GetAttribute("Mounted") == true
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
	setMultiplier(model, 1)
	if player:GetAttribute("Mounted") ~= nil or player:GetAttribute("MountId") ~= nil then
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
	setMultiplier(model, 1 + def.Speed)
	player:SetAttribute("MountId", def.Id)
	player:SetAttribute("MountSeatHeight", Mounts.SeatHeight(def.Id)) -- HeroAnimator raises the rider by it
	player:SetAttribute("Mounted", true)
	return true
end

local function inCombat(player: Player): boolean
	return os.clock() - (lastCombat[player] or -math.huge) < Mounts.CombatLock
end

local function canRideHere(player: Player): (boolean, string?)
	if player:GetAttribute("InWorld") ~= true then
		return false, nil
	end
	if player:GetAttribute("InOnlineRun") == true then
		return false, "Mounts can't be summoned in dungeons."
	end
	return true, nil
end

local function startCast(player: Player)
	local ok, why = canRideHere(player)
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
	local mountId = defaultMount(hero)
	if not mountId then
		OnlineNet.Toast(player, "You don't own a mount yet. Djedi's Caravan in Helios' Rest sells them (J: Stable).", "Warn")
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
	if model:GetAttribute("Status_Casting") ~= nil then
		local endsAt = model:GetAttribute("Status_Casting")
		if typeof(endsAt) == "number" and endsAt > workspace:GetServerTimeNow() then
			return -- busy casting something else
		end
	end
	local token = states.BeginCast(model, Mounts.CastTime, 0, true)
	local cast: Cast = { Token = token, Model = model, Id = mountId }
	casting[player] = cast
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
		local stillOk = canRideHere(player)
		if stillOk and player.Character == model then
			mountNow(player, mountId)
		end
	end)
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

----------------------------------------------------------------------------------------------------
-- Stable
----------------------------------------------------------------------------------------------------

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
	local achievements = getAchievementService()
	if achievements and type(achievements.SetMax) == "function" then
		pcall(achievements.SetMax, player, "MountsOwned", #ownedList(hero))
	end
	return true
end

function MountService.RollEventDrop(player: Player, chanceMult: number?): string?
	local hero = heroOf(player)
	if not hero then
		return nil
	end
	local mult = if type(chanceMult) == "number" and chanceMult == chanceMult then math.max(chanceMult, 0) else 1
	for _, def in Mounts.List() do
		if def.Unlock.Kind == "Event" and not hero.Mounts[def.Id] and math.random() < (def.Unlock.Chance or 0) * mult then
			if MountService.Grant(player, def.Id, "Event") then
				return def.Id
			end
		end
	end
	return nil
end

local function setMount(player: Player, mountId: any)
	local hero = heroOf(player)
	if not hero or not OnlineNet.IsString(mountId, 64) or not hero.Mounts[mountId] or not Mounts.Get(mountId) then
		return
	end
	hero.Mount = mountId
	markDirty(player)
	MountService.Publish(player)
	if MountService.IsMounted(player) and player:GetAttribute("MountId") ~= mountId then
		mountNow(player, mountId) -- swap in place
	end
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
	if not def or not hero or def.Unlock.Kind ~= "Vendor" then
		return
	end
	if hero.Mounts[def.Id] then
		OnlineNet.Toast(player, `You already own the {def.Name}.`, "Warn")
		return
	end
	if def.Unlock.Level and (tonumber(hero.Level) or 1) < def.Unlock.Level then
		OnlineNet.Toast(player, `The {def.Name} needs level {def.Unlock.Level}.`, "Warn")
		return
	end
	if not OnlineNet.IsStudio then
		local npcId = vendorNpc(def.Unlock.Vendor)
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
	if not inventory.SpendGold(player, def.Unlock.Gold or 0) then
		OnlineNet.Toast(player, "Not enough gold.", "Warn")
		return
	end
	MountService.Grant(player, def.Id, "Vendor")
end

-- Quest and achievement mounts the hero earned before (or while this service was missing).
local function grantEarned(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	local quests = type(hero.Quests) == "table" and type(hero.Quests.Done) == "table" and hero.Quests.Done or {}
	local achievements = type(hero.Achievements) == "table" and hero.Achievements or {}
	for _, def in Mounts.List() do
		local unlock = def.Unlock
		if not hero.Mounts[def.Id] then
			if (unlock.Kind == "Quest" and quests[unlock.Quest] == true)
				or (unlock.Kind == "Achievement" and achievements[unlock.Achievement] ~= nil)
			then
				MountService.Grant(player, def.Id, unlock.Kind)
			end
		end
	end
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

local function onDamaged(target: Model, amount: number, source: Model?)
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
	end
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
	player:GetAttributeChangedSignal("InOnlineRun"):Connect(function()
		if player:GetAttribute("InOnlineRun") == true then
			MountService.Dismount(player, "Dungeon")
		end
	end)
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

local function debugMountNow(player: Player)
	local hero = heroOf(player)
	local mountId = hero and defaultMount(hero)
	if not mountId then
		debugGrant(player, "sand_strider")
		mountId = hero and defaultMount(hero)
	end
	if mountId then
		mountNow(player, mountId)
	end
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
	training.RegisterDebugCommand("GrantMount", function(name: any, mountId: any)
		local player = target(name)
		return if player then debugGrant(player, mountId) else "no player"
	end)
	training.RegisterDebugCommand("MountNow", function(name: any)
		local player = target(name)
		if player then
			debugMountNow(player)
		end
		return player and player:GetAttribute("MountId")
	end)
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
	OnlineNet.On("Dismount", function(player)
		MountService.Dismount(player, "Action")
	end)
	OnlineNet.On("SetMount", setMount)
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
	OnlineNet.On("DebugMountNow", function(player)
		if OnlineNet.IsStudio then
			debugMountNow(player)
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
	end)
end

return MountService
