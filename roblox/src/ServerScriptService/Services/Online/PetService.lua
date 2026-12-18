-- Pantheon Online companions (roblox/ONLINE.md "Mounts and Companions", project 4). Definitions: Shared/Online/Pets.
-- The server owns everything a companion does; every client renders every player's companion
-- (Controllers/Online/PetController) from player attributes, so a companion costs the server no parts at all.
--
-- Data: Hero.Stable (shared with MountService, opaque to ProfileService) = { Pets = { [petId] = { Xp, Level, Name? } },
--   Pet = petId? (the one following you), LastPet = petId? (what the hotkey brings back), FavPets = { [petId] = true },
--   FavMounts (MountService's) }.
--
-- A companion: OnlineAction SetPet(petId | "") summons / dismisses one; TogglePet() (key ]) brings back the last one or
-- dismisses; PetRandom() summons a random favourite. Player attributes (read by every client): PetId, PetName (the
-- TextService-filtered name, "" when unnamed), PetLevel. Companions are hidden and do nothing while their owner is in a
-- duel (player attribute Dueling); outside the world (InWorld false) PetId is cleared.
--
-- Levels: kills of world / dungeon mobs the owner helped kill (damage tags) give the active companion XP (Pets.Xp:
-- 1, elite 3, boss 10) up to Pets.MaxLevel 30; tiers at 10 and 25 grow the model (client) and the utility (Pets.Value /
-- Pets.Radius). Level-ups fire OnlineEvent "PetLevel" { Id, Level, Tier, TierUp }.
--
-- Utilities (one per species, Pets.Defs Utility.Kind; all skipped while dead, in a duel or out of the world):
--   GoldMagnet / Fetch  every 0.5 s: LootService.CollectNear(owner, root, radius, kinds) (only with the setting
--                       Companion Auto-loot on: player attribute Pref_CompanionLoot ~= false); "PetAct" Fetch to the owner
--   SecretSense         every 3 s: the nearest unfound secret (SecretsService.Found / Position, Secrets.ForZone) within
--                       radius, once a minute per secret: "PetAct" Sense { Position, Name } to the owner
--   GoldFind            LootService.DropListeners: a Gold drop for the owner adds floor(Amount x value) gold at once
--   Pings               every Every s while the owner is in combat (MountService.InCombat) and not riding:
--                       CombatService.ApplyDamage on the nearest living hostile mob within radius (Source = the owner's
--                       character, AbilityId "PetPing"); "PetAct" Ping { Target } to everyone (the bolt VFX)
--   Mend                every Every s while hurt: CombatService.Heal(owner, owner, max health x value, "Pet")
--   Swift               MountService.SetPetSpeed(owner, value) while out of combat, 0 in combat
--   Forage              on each credited kill, a value chance: ProfessionService.Give(the zone's herb or ore, 1)
--
-- Getting companions (Pets.Defs Unlock, the kinds of Shared/Online/Mounts): "Quest" (QuestService.Completed),
--   "Achievement" (AchievementService Rewards.Pet, and on load), "Shop" BuyPet(petId) for Ambrosia
--   (CosmeticService.SpendAmbrosia), "Drop" PetService.RollDrop(player, source) (MountService.RollDrop calls it), and
--   "Patron" / "Paragon" (MountService.Earned) on load and every 8 s.
-- Names: RenamePet(petId, text): 1-20 characters, one rename per player per Pets.RenameCooldown (60) s, filtered with
--   TextService:FilterStringAsync + GetNonChatStringForBroadcastAsync (a failed filter shows nothing); the raw text is
--   saved and filtered again whenever the companion is summoned (the author is always in the server).
--
-- API: PetService.Grant(player, petId, source?) -> boolean, PetService.Owns(player, petId) -> boolean,
--   PetService.RollDrop(player, source, chanceMult?) -> petId?, PetService.Active(player) -> petId?,
--   PetService.Publish(player), PetService.Start().
-- OnlineEvent fired: "Pets" { Owned = { { Id, Level, Xp, Need, Name } }, Pet = petId | false, Favs = { petId },
--   RenameIn = seconds }, "PetGranted" { Id, Source }, "PetLevel" { Id, Level, Tier, TierUp }, "PetAct" { Owner (userId),
--   Kind = "Fetch" | "Sense" | "Gold" | "Ping" | "Mend" | "Forage", Points? | Position? | Target? | Amount? | Text? },
--   "Toast".
-- Debug (TrainingService.RegisterDebugCommand): GivePet(playerName?, petId | "all"), PetLevel(playerName?, level),
--   PetSummon(playerName?, petId).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local Pets = require(ReplicatedStorage.Shared.Online.Pets)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getMountService = OnlineNet.Lazy("Online/MountService")
local getLootService = OnlineNet.Lazy("Online/LootService")
local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getSecretsService = OnlineNet.Lazy("Online/SecretsService")
local getProfessionService = OnlineNet.Lazy("Online/ProfessionService")
local getAchievementService = OnlineNet.Lazy("Online/AchievementService")
local getCosmeticService = OnlineNet.Lazy("Online/CosmeticService")
local getQuestService = OnlineNet.Lazy("Online/QuestService")
local getCombatService = OnlineNet.Lazy("CombatService")
local getMobService = OnlineNet.Lazy("Trials/MobService")
local getTrainingService = OnlineNet.Lazy("TrainingService")

local PetService = {}

local TICK = 0.25
local LOOT_EVERY = 0.5
local SENSE_EVERY = 3
local SENSE_REPEAT = 60
local EARNED_POLL = 8
local LOOT_KINDS = {
	GoldMagnet = { Gold = true },
	Fetch = { Item = true, Rune = true, Echo = true },
}

type Runtime = {
	Clock: { [string]: number },
	Sensed: { [string]: number },
	RenameAt: number,
	NameFor: string?, -- the pet whose filtered name is on the attribute
	Filtered: { [string]: string }, -- raw name -> its filtered text (this session)
	Filtering: { [string]: boolean },
}

local started = false
local runtime: { [Player]: Runtime } = {}
local tags: { [Model]: { [Player]: boolean } } = setmetatable({}, { __mode = "k" }) :: any

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function call(module: any, name: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil
	end
	return pcall(module[name], ...)
end

local function rt(player: Player): Runtime
	local r = runtime[player]
	if not r then
		r = { Clock = {}, Sensed = {}, RenameAt = -math.huge, NameFor = nil, Filtered = {}, Filtering = {} }
		runtime[player] = r
	end
	return r
end

local function heroOf(player: Player): any
	local ok, hero = call(getProfileService(), "Active", player)
	if not ok or type(hero) ~= "table" then
		return nil
	end
	if type(hero.Stable) ~= "table" then
		hero.Stable = {}
	end
	local stable = hero.Stable
	if type(stable.Pets) ~= "table" then
		stable.Pets = {}
	end
	if type(stable.FavPets) ~= "table" then
		stable.FavPets = {}
	end
	-- sanitize (saved data is opaque to ProfileService)
	for id, entry in stable.Pets do
		if not Pets.Get(id) or type(entry) ~= "table" then
			stable.Pets[id] = nil
		else
			entry.Level = math.clamp(math.floor(tonumber(entry.Level) or 1), 1, Pets.MaxLevel)
			entry.Xp = math.max(math.floor(tonumber(entry.Xp) or 0), 0)
			if type(entry.Name) ~= "string" or #entry.Name > 64 then
				entry.Name = nil
			end
		end
	end
	if stable.Pet ~= nil and not stable.Pets[stable.Pet] then
		stable.Pet = nil
	end
	if stable.LastPet ~= nil and not stable.Pets[stable.LastPet] then
		stable.LastPet = nil
	end
	return hero
end

local function markDirty(player: Player, soon: boolean?)
	local profiles = getProfileService()
	call(profiles, "MarkDirty", player)
	if soon then
		call(profiles, "SaveSoon", player)
	end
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
	local ok, isAlive = call(getCombatService(), "IsAlive", character)
	if ok and isAlive == false then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return not humanoid or humanoid.Health > 0
end

local function active(player: Player): (string?, any)
	local id = player:GetAttribute("PetId")
	if type(id) ~= "string" then
		return nil, nil
	end
	return id, Pets.Get(id)
end

-- whether the companion's utility may run now
local function working(player: Player): boolean
	return player:GetAttribute("InWorld") == true
		and (player:GetAttribute("Dueling") == nil or player:GetAttribute("Dueling") == false)
		and alive(player)
end

function PetService.Active(player: Player): string?
	return (active(player))
end

function PetService.Owns(player: Player, petId: string): boolean
	local hero = heroOf(player)
	return hero ~= nil and hero.Stable.Pets[petId] ~= nil
end

local filterName: (Player, string) -> string?

function PetService.Publish(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	local r = rt(player)
	local owned = {}
	for _, def in Pets.List() do
		local entry = hero.Stable.Pets[def.Id]
		if entry then
			local raw = entry.Name
			local shown = ""
			if raw then
				if r.Filtered[raw] then
					shown = r.Filtered[raw]
				elseif not r.Filtering[raw] then
					-- filter once per session, then publish again
					r.Filtering[raw] = true
					task.spawn(function()
						r.Filtered[raw] = filterName(player, raw) or ""
						r.Filtering[raw] = nil
						if player.Parent == Players then
							PetService.Publish(player)
						end
					end)
				end
			end
			table.insert(owned, {
				Id = def.Id,
				Level = entry.Level,
				Xp = entry.Xp,
				Need = if entry.Level >= Pets.MaxLevel then 0 else Pets.XpToNext(entry.Level),
				Name = shown,
			})
		end
	end
	local favs = {}
	for _, def in Pets.List() do
		if hero.Stable.Pets[def.Id] and hero.Stable.FavPets[def.Id] == true then
			table.insert(favs, def.Id)
		end
	end
	OnlineNet.Fire(player, "Pets", {
		Owned = owned,
		Pet = hero.Stable.Pet or false,
		Favs = favs,
		RenameIn = math.max(math.ceil(r.RenameAt + Pets.RenameCooldown - os.clock()), 0),
	})
end

local function recount(player: Player, hero: any)
	local n, best = 0, 0
	for _, entry in hero.Stable.Pets do
		n += 1
		best = math.max(best, entry.Level or 1)
	end
	local achievements = getAchievementService()
	call(achievements, "SetMax", player, "PetsOwned", n)
	call(achievements, "SetMax", player, "PetMaxLevel", best)
end

----------------------------------------------------------------------------------------------------
-- Names (TextService)
----------------------------------------------------------------------------------------------------

filterName = function(player: Player, raw: string): string?
	local ok, result = pcall(function()
		return TextService:FilterStringAsync(raw, player.UserId)
	end)
	if not ok or not result then
		return nil
	end
	local okText, text = pcall(function()
		return (result :: TextFilterResult):GetNonChatStringForBroadcastAsync()
	end)
	return if okText and type(text) == "string" then text else nil
end

-- Puts the filtered name of the active companion on the PetName attribute (filtered again on every summon).
local function refreshName(player: Player, hero: any)
	local petId = hero.Stable.Pet
	local entry = petId and hero.Stable.Pets[petId]
	local r = rt(player)
	r.NameFor = petId
	if not entry or not entry.Name then
		player:SetAttribute("PetName", "")
		return
	end
	local raw = entry.Name
	task.spawn(function()
		local r2 = rt(player)
		local text = r2.Filtered[raw] or filterName(player, raw)
		if text then
			r2.Filtered[raw] = text
		end
		if player.Parent == Players and r.NameFor == petId and entry.Name == raw then
			player:SetAttribute("PetName", text or "")
		end
	end)
end

local function sanitizeRaw(text: any): string?
	if type(text) ~= "string" or #text > Pets.NameMax * 8 then
		return nil -- (the cap keeps the gsubs below cheap on a huge client string)
	end
	text = text:gsub("[%c]", ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s%s+", " ")
	if text == "" then
		return ""
	end
	local len = utf8.len(text)
	if not len or len > Pets.NameMax then
		return nil
	end
	return text
end

local function renamePet(player: Player, petId: any, text: any)
	local hero = heroOf(player)
	if not hero or not OnlineNet.IsString(petId, 64) then
		return
	end
	local entry = hero.Stable.Pets[petId]
	if not entry then
		return
	end
	local raw = sanitizeRaw(text)
	if raw == nil then
		OnlineNet.Toast(player, `Names are 1-{Pets.NameMax} characters.`, "Warn")
		return
	end
	local r = rt(player)
	local wait = r.RenameAt + Pets.RenameCooldown - os.clock()
	if wait > 0 then
		OnlineNet.Toast(player, `You can rename a companion again in {math.ceil(wait)} s.`, "Warn")
		return
	end
	r.RenameAt = os.clock()
	if raw == "" then
		entry.Name = nil
	else
		local filtered = filterName(player, raw)
		if not filtered then
			OnlineNet.Toast(player, "That name couldn't be checked right now. Try again in a minute.", "Warn")
			return
		end
		entry.Name = raw
		r.Filtered[raw] = filtered
		if filtered ~= raw then
			OnlineNet.Toast(player, "Part of that name was filtered.", "Warn")
		end
	end
	markDirty(player)
	if hero.Stable.Pet == petId then
		refreshName(player, hero)
	end
	task.delay(0.6, PetService.Publish, player)
end

----------------------------------------------------------------------------------------------------
-- Summon / dismiss
----------------------------------------------------------------------------------------------------

local function applyAttributes(player: Player, hero: any?)
	hero = hero or heroOf(player)
	local petId = hero and hero.Stable.Pet
	local inWorld = player:GetAttribute("InWorld") == true
	if not hero or not petId or not inWorld then
		player:SetAttribute("PetId", nil)
		player:SetAttribute("PetLevel", nil)
		player:SetAttribute("PetName", nil)
		rt(player).NameFor = nil
		call(getMountService(), "SetPetSpeed", player, 0)
		return
	end
	local entry = hero.Stable.Pets[petId]
	player:SetAttribute("PetLevel", entry.Level)
	if player:GetAttribute("PetId") ~= petId or rt(player).NameFor ~= petId then
		player:SetAttribute("PetId", petId)
		refreshName(player, hero)
	end
	local def = Pets.Get(petId)
	if not def or def.Utility.Kind ~= "Swift" then
		call(getMountService(), "SetPetSpeed", player, 0)
	end
end

local function setPet(player: Player, petId: any)
	local hero = heroOf(player)
	if not hero then
		return
	end
	if petId == "" or petId == nil or petId == false then
		if hero.Stable.Pet then
			hero.Stable.LastPet = hero.Stable.Pet
		end
		hero.Stable.Pet = nil
	elseif OnlineNet.IsString(petId, 64) and hero.Stable.Pets[petId] then
		hero.Stable.Pet = petId
		hero.Stable.LastPet = petId
	else
		return
	end
	markDirty(player)
	applyAttributes(player, hero)
	PetService.Publish(player)
end

local function togglePet(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	if hero.Stable.Pet then
		setPet(player, "")
		return
	end
	local pick = hero.Stable.LastPet
	if not pick then
		for _, def in Pets.List() do
			if hero.Stable.Pets[def.Id] then
				pick = def.Id
				break
			end
		end
	end
	if pick then
		setPet(player, pick)
	else
		OnlineNet.Toast(player, "You have no companion yet. Open the Stable ([) to see where to find one.", "Warn")
	end
end

local function petRandom(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	local pool, all = {}, {}
	for _, def in Pets.List() do
		if hero.Stable.Pets[def.Id] and def.Id ~= hero.Stable.Pet then
			table.insert(all, def.Id)
			if hero.Stable.FavPets[def.Id] then
				table.insert(pool, def.Id)
			end
		end
	end
	if #pool == 0 then
		pool = all
	end
	if #pool > 0 then
		setPet(player, pool[math.random(1, #pool)])
	end
end

local function favPet(player: Player, petId: any, on: any)
	local hero = heroOf(player)
	if not hero or not OnlineNet.IsString(petId, 64) or not hero.Stable.Pets[petId] then
		return
	end
	hero.Stable.FavPets[petId] = if on == true then true else nil
	markDirty(player)
	PetService.Publish(player)
end

----------------------------------------------------------------------------------------------------
-- Getting companions
----------------------------------------------------------------------------------------------------

function PetService.Grant(player: Player, petId: any, source: string?): boolean
	local def = Pets.Get(petId)
	local hero = heroOf(player)
	if not def or not hero or hero.Stable.Pets[def.Id] then
		return false
	end
	hero.Stable.Pets[def.Id] = { Xp = 0, Level = 1 }
	local first = hero.Stable.Pet == nil and hero.Stable.LastPet == nil
	if first then
		hero.Stable.Pet = def.Id -- the first companion comes out at once
		hero.Stable.LastPet = def.Id
		applyAttributes(player, hero)
	end
	markDirty(player, true)
	PetService.Publish(player)
	OnlineNet.Fire(player, "PetGranted", { Id = def.Id, Source = source or "Unknown" })
	recount(player, hero)
	return true
end

function PetService.RollDrop(player: Player, source: string, chanceMult: number?): string?
	local hero = heroOf(player)
	if not hero or type(source) ~= "string" then
		return nil
	end
	local mult = if type(chanceMult) == "number" and chanceMult == chanceMult then math.max(chanceMult, 0) else 1
	for _, def in Pets.List() do
		local unlock = def.Unlock
		if unlock.Kind == "Drop" and unlock.Source == source and not hero.Stable.Pets[def.Id] and math.random() < (unlock.Chance or 0) * mult then
			if PetService.Grant(player, def.Id, "Drop") then
				return def.Id
			end
		end
	end
	return nil
end

local function grantEarned(player: Player)
	local hero = heroOf(player)
	local mounts = getMountService()
	if not hero or not mounts or type(mounts.Earned) ~= "function" then
		return
	end
	for _, def in Pets.List() do
		if not hero.Stable.Pets[def.Id] then
			local ok, earned = pcall(mounts.Earned, player, hero, def.Unlock)
			if ok and earned then
				PetService.Grant(player, def.Id, def.Unlock.Kind)
			end
		end
	end
	recount(player, hero)
end

local function buyPet(player: Player, petId: any)
	local def = OnlineNet.IsString(petId, 64) and Pets.Get(petId)
	local hero = heroOf(player)
	if not def or not hero or def.Unlock.Kind ~= "Shop" then
		return
	end
	if hero.Stable.Pets[def.Id] then
		OnlineNet.Toast(player, `You already have the {def.Name}.`, "Warn")
		return
	end
	local ok, paid = call(getCosmeticService(), "SpendAmbrosia", player, def.Unlock.Ambrosia or 0, "Pet:" .. def.Id)
	if ok and paid == true then
		PetService.Grant(player, def.Id, "Shop")
	elseif ok then
		OnlineNet.Toast(player, "Not enough Ambrosia.", "Warn")
	end
end

----------------------------------------------------------------------------------------------------
-- Levels
----------------------------------------------------------------------------------------------------

local function addXp(player: Player, amount: number)
	local hero = heroOf(player)
	local petId = hero and hero.Stable.Pet
	local entry = petId and hero.Stable.Pets[petId]
	if not entry or entry.Level >= Pets.MaxLevel then
		return
	end
	entry.Xp += amount
	local leveled, tierUp = false, false
	while entry.Level < Pets.MaxLevel and entry.Xp >= Pets.XpToNext(entry.Level) do
		entry.Xp -= Pets.XpToNext(entry.Level)
		local before = Pets.TierOf(entry.Level)
		entry.Level += 1
		leveled = true
		tierUp = tierUp or Pets.TierOf(entry.Level) > before
	end
	if entry.Level >= Pets.MaxLevel then
		entry.Xp = 0
	end
	markDirty(player)
	if leveled then
		player:SetAttribute("PetLevel", entry.Level)
		OnlineNet.Fire(player, "PetLevel", { Id = petId, Level = entry.Level, Tier = Pets.TierOf(entry.Level), TierUp = tierUp })
		recount(player, hero)
		PetService.Publish(player)
	end
end

----------------------------------------------------------------------------------------------------
-- Utilities
----------------------------------------------------------------------------------------------------

local function due(r: Runtime, key: string, every: number): boolean
	local t = os.clock()
	if t - (r.Clock[key] or -math.huge) >= every then
		r.Clock[key] = t
		return true
	end
	return false
end

local function inCombat(player: Player): boolean
	local ok, result = call(getMountService(), "InCombat", player)
	return ok and result == true
end

local function hostileMobNear(player: Player, center: Vector3, radius: number): Model?
	local combat = getCombatService()
	local mobs = getMobService()
	local character = player.Character
	if not combat or not mobs or not character then
		return nil
	end
	local best, bestD = nil, radius
	local ok, all = call(combat, "GetCombatants")
	if not ok or type(all) ~= "table" then
		return nil
	end
	for model in all do
		if typeof(model) == "Instance" and model ~= character and model:GetAttribute("IsMob") == true and model.Parent then
			local root = model:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") then
				local d = (root.Position - center).Magnitude
				if d < bestD then
					local okAlive, isAlive = call(combat, "IsAlive", model)
					local okHostile, hostile = call(combat, "CanAffect", character, model, "Enemies")
					if okAlive and isAlive and okHostile and hostile then
						best, bestD = model, d
					end
				end
			end
		end
	end
	return best
end

local function senseSecret(player: Player, r: Runtime, center: Vector3, radius: number)
	local zoneId = player:GetAttribute("OnlineZone")
	local secrets = getSecretsService()
	if type(zoneId) ~= "string" or not secrets then
		return
	end
	local okFound, found = call(secrets, "Found", player)
	found = if okFound and type(found) == "table" then found else {}
	local okData, Secrets = pcall(require, ReplicatedStorage.Shared.Online.Secrets)
	if not okData then
		return
	end
	local best, bestD, bestEntry = nil, radius, nil
	for _, entry in Secrets.ForZone(zoneId) do
		if not found[entry.Id] and os.clock() - (r.Sensed[entry.Id] or -math.huge) > SENSE_REPEAT then
			local okPos, at = call(secrets, "Position", entry.Id)
			if okPos and typeof(at) == "Vector3" then
				local d = (Vector3.new(at.X, center.Y, at.Z) - center).Magnitude
				if d < bestD then
					best, bestD, bestEntry = at, d, entry
				end
			end
		end
	end
	if best and bestEntry then
		r.Sensed[bestEntry.Id] = os.clock()
		OnlineNet.Fire(player, "PetAct", {
			Owner = player.UserId,
			Kind = "Sense",
			Position = best,
			Text = if type(bestEntry.Kind) == "string" then bestEntry.Kind else "Secret",
		})
	end
end

local function pingFoe(player: Player, def: any, level: number, center: Vector3)
	if player:GetAttribute("Mounted") == true or not inCombat(player) then
		return
	end
	local target = hostileMobNear(player, center, Pets.Radius(def, level) or 28)
	if not target then
		return
	end
	local maxHealth = tonumber(target:GetAttribute("MaxHealth")) or 0
	if maxHealth <= 0 then
		return
	end
	local scale = if target:GetAttribute("Boss") == true or target:GetAttribute("WorldBoss") ~= nil then 0.08
		elseif target:GetAttribute("Elite") ~= nil and target:GetAttribute("Elite") ~= false then 0.4
		else 1
	local amount = math.max(math.floor(maxHealth * Pets.Value(def, level) * scale + 0.5), 1)
	OnlineNet.FireAll("PetAct", { Owner = player.UserId, Kind = "Ping", Target = target })
	task.delay(0.18, function()
		if target.Parent and player.Character then
			call(getCombatService(), "ApplyDamage", { Target = target, Amount = amount, Source = player.Character, AbilityId = "PetPing" })
		end
	end)
end

local function mend(player: Player, def: any, level: number)
	local character = player.Character
	if not character then
		return
	end
	local health = tonumber(character:GetAttribute("Health")) or 0
	local maxHealth = tonumber(character:GetAttribute("MaxHealth")) or 0
	if maxHealth <= 0 or health >= maxHealth or health <= 0 then
		return
	end
	local ok, healed = call(getCombatService(), "Heal", character, character, maxHealth * Pets.Value(def, level), "Pet")
	if ok and type(healed) == "number" and healed > 0 then
		OnlineNet.FireAll("PetAct", { Owner = player.UserId, Kind = "Mend", Amount = math.floor(healed + 0.5) })
	end
end

local function tickPlayer(player: Player)
	local petId, def = active(player)
	if not petId or not def then
		return
	end
	local r = rt(player)
	local level = tonumber(player:GetAttribute("PetLevel")) or 1
	local kind = def.Utility.Kind
	if not working(player) then
		if kind == "Swift" then
			call(getMountService(), "SetPetSpeed", player, 0)
		end
		return
	end
	local root = rootOf(player)
	if not root then
		return
	end
	local center = root.Position
	if LOOT_KINDS[kind] then
		if player:GetAttribute("Pref_CompanionLoot") ~= false and due(r, "Loot", LOOT_EVERY) then
			local ok, points = call(getLootService(), "CollectNear", player, center, Pets.Radius(def, level) or 16, LOOT_KINDS[kind])
			if ok and type(points) == "table" and #points > 0 then
				OnlineNet.Fire(player, "PetAct", { Owner = player.UserId, Kind = "Fetch", Points = points })
			end
		end
	elseif kind == "SecretSense" then
		if due(r, "Sense", SENSE_EVERY) then
			senseSecret(player, r, center, Pets.Radius(def, level) or 70)
		end
	elseif kind == "Pings" then
		if due(r, "Ping", def.Utility.Every or 2.5) then
			pingFoe(player, def, level, center)
		end
	elseif kind == "Mend" then
		if due(r, "Mend", def.Utility.Every or 3) then
			mend(player, def, level)
		end
	elseif kind == "Swift" then
		call(getMountService(), "SetPetSpeed", player, if inCombat(player) then 0 else Pets.Value(def, level))
	end
end

local function onDrop(player: Player, view: any)
	if type(view) ~= "table" or view.Kind ~= "Gold" then
		return
	end
	local petId, def = active(player)
	if not petId or not def or def.Utility.Kind ~= "GoldFind" or not working(player) then
		return
	end
	local level = tonumber(player:GetAttribute("PetLevel")) or 1
	local bonus = math.max(math.floor((tonumber(view.Amount) or 0) * Pets.Value(def, level)), 1)
	local ok, added = call(getInventoryService(), "AddGold", player, bonus)
	if ok and added == true then
		OnlineNet.Fire(player, "PetAct", { Owner = player.UserId, Kind = "Gold", Amount = bonus, Position = view.Position })
	end
end

local function forage(player: Player, def: any, level: number, at: Vector3)
	if math.random() >= Pets.Value(def, level) then
		return
	end
	local zoneId = player:GetAttribute("OnlineZone")
	local okData, Professions = pcall(require, ReplicatedStorage.Shared.Online.Professions)
	local nodes = okData and type(zoneId) == "string" and Professions.Nodes[zoneId]
	if not nodes then
		return
	end
	local options = {}
	for _, key in { "Herb", "Ore" } do
		if nodes[key] and nodes[key].Material then
			table.insert(options, nodes[key].Material)
		end
	end
	if #options == 0 then
		return
	end
	local materialId = options[math.random(1, #options)]
	local ok, given = call(getProfessionService(), "Give", player, materialId, 1)
	if ok and given ~= false then
		local material = Professions.Material(materialId)
		OnlineNet.Fire(player, "PetAct", {
			Owner = player.UserId,
			Kind = "Forage",
			Position = at,
			Text = if material then material.Name else materialId,
		})
	end
end

----------------------------------------------------------------------------------------------------
-- Kill credit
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
	if not (amount and amount > 0) or typeof(target) ~= "Instance" or target:GetAttribute("IsMob") ~= true then
		return
	end
	local player = ownerPlayer(source)
	if player then
		local set = tags[target]
		if not set then
			set = {}
			tags[target] = set
		end
		set[player] = true
	end
end

local function onMobDied(model: Model, killer: Model?)
	if typeof(model) ~= "Instance" then
		return
	end
	local set = tags[model] or {}
	tags[model] = nil
	local killerPlayer = ownerPlayer(killer)
	if killerPlayer then
		set[killerPlayer] = true
	end
	if model:GetAttribute("MobSummoned") ~= nil then
		return
	end
	local boss = model:GetAttribute("Boss") == true or model:GetAttribute("WorldBoss") ~= nil
	local elite = model:GetAttribute("Elite") ~= nil and model:GetAttribute("Elite") ~= false
	local xp = if boss then Pets.Xp.Boss elseif elite then Pets.Xp.Elite else Pets.Xp.Normal
	local root = model:FindFirstChild("HumanoidRootPart")
	local at = if root and root:IsA("BasePart") then root.Position else Vector3.zero
	for player in set do
		if player.Parent == Players and working(player) then
			local petId, def = active(player)
			if petId and def then
				addXp(player, xp)
				if def.Utility.Kind == "Forage" then
					forage(player, def, tonumber(player:GetAttribute("PetLevel")) or 1, at)
				end
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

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
	training.RegisterDebugCommand("GivePet", function(name: any, petId: any)
		local player = target(name)
		if not player then
			return "no player"
		end
		local n = 0
		if petId == nil or petId == "all" or petId == "" then
			for _, def in Pets.List() do
				if PetService.Grant(player, def.Id, "Debug") then
					n += 1
				end
			end
		elseif PetService.Grant(player, petId, "Debug") then
			n = 1
		end
		return `granted {n}`
	end)
	training.RegisterDebugCommand("PetSummon", function(name: any, petId: any)
		local player = target(name)
		if not player then
			return "no player"
		end
		if type(petId) == "string" then
			PetService.Grant(player, petId, "Debug")
		end
		setPet(player, petId or "")
		return player:GetAttribute("PetId")
	end)
	training.RegisterDebugCommand("PetLevel", function(name: any, level: any)
		local player = target(name)
		local hero = player and heroOf(player)
		local petId = hero and hero.Stable.Pet
		if not player or not hero or not petId then
			return "no active companion"
		end
		local entry = hero.Stable.Pets[petId]
		local before = Pets.TierOf(entry.Level)
		entry.Level = math.clamp(math.floor(tonumber(level) or 1), 1, Pets.MaxLevel)
		entry.Xp = 0
		player:SetAttribute("PetLevel", entry.Level)
		OnlineNet.Fire(player, "PetLevel", { Id = petId, Level = entry.Level, Tier = Pets.TierOf(entry.Level), TierUp = Pets.TierOf(entry.Level) > before })
		markDirty(player)
		recount(player, hero)
		PetService.Publish(player)
		return `{petId} level {entry.Level}`
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function PetService.Start()
	if started then
		return
	end
	started = true

	local combat = getCombatService()
	if combat and type(combat.DamagedListeners) == "table" then
		table.insert(combat.DamagedListeners, onDamaged)
	end
	local mobs = getMobService()
	if mobs and mobs.Died then
		mobs.Died:Connect(onMobDied)
	end
	local loot = getLootService()
	if loot and type(loot.DropListeners) == "table" then
		table.insert(loot.DropListeners, onDrop)
	end
	local quests = getQuestService()
	if quests and quests.Completed then
		quests.Completed:Connect(function(player: Player, questId: string)
			for _, def in Pets.List() do
				if def.Unlock.Kind == "Quest" and def.Unlock.Quest == questId then
					PetService.Grant(player, def.Id, "Quest")
				end
			end
		end)
	end
	local achievements = getAchievementService()
	if achievements and achievements.Unlocked then
		achievements.Unlocked:Connect(function(player: Player)
			grantEarned(player)
		end)
	end
	local profiles = getProfileService()
	if profiles then
		local function ready(player: Player)
			task.defer(function()
				grantEarned(player)
				applyAttributes(player)
				PetService.Publish(player)
			end)
		end
		profiles.Loaded:Connect(ready)
		profiles.ActiveChanged:Connect(ready)
	end

	OnlineNet.On("SetPet", setPet)
	OnlineNet.On("TogglePet", togglePet)
	OnlineNet.On("PetRandom", petRandom)
	OnlineNet.On("FavPet", favPet)
	OnlineNet.On("RenamePet", renamePet)
	OnlineNet.On("BuyPet", buyPet)
	OnlineNet.On("GetState", PetService.Publish)
	OnlineNet.On("GetPets", PetService.Publish)
	if OnlineNet.IsStudio then
		task.defer(registerDebugCommands)
	end

	local function watch(player: Player)
		player:GetAttributeChangedSignal("InWorld"):Connect(function()
			applyAttributes(player)
		end)
	end
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(function(player)
		runtime[player] = nil
	end)

	local acc, earnedAcc = 0, 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		earnedAcc += dt
		if acc >= TICK then
			acc = 0
			for _, player in Players:GetPlayers() do
				if player:GetAttribute("PetId") ~= nil then
					local ok, err = pcall(tickPlayer, player)
					if not ok then
						warn(`[PetService] {player.Name}: {err}`)
					end
				end
			end
		end
		if earnedAcc >= EARNED_POLL then
			earnedAcc = 0
			for _, player in Players:GetPlayers() do
				if player:GetAttribute("InWorld") == true then
					task.spawn(grantEarned, player)
				end
			end
		end
	end)
end

return PetService
