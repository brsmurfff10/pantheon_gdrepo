--!strict
-- Pantheon Online weekly boss challenge (roblox/ONLINE.md "Endgame loops"; data in Shared/Online/WeeklyChallenge):
-- each UTC week one Myth boss event (Shared/Online/WorldEvents "MythBoss_*") is featured with 1-2 modifiers, applied
-- when it rises (WorldEventService.MythBossSpawned), and the first successful kill of it that week pays every hero
-- who earned a tier a bonus chest (WorldEventService.Rewarded). Hero.Endgame.Weekly.Week = the last week claimed.
--
-- Modifiers on the boss model (attribute WeeklyMods = "Enraged,Warded"):
--   Enraged     a CombatService.DamageFilters entry: its hits x DamageMult
--   Fortified   MaxHealth / BaseMaxHealth / Health x HealthMult as it rises (the event's per-hero scaling keeps ratios)
--   Reinforced  every Interval s (while it lives and has a target nearby) Count adds from the zone's camp pools join,
--               up to MaxAlive, spawned as event mobs (WorldEventService.SpawnEventMob)
--   Warded      crossing each health threshold: CharacterStateService "Invulnerable" for Duration s (attribute
--               WeeklyWarded) and WardAdds adds
--
-- ReplicatedStorage attributes (every client): WeeklyWeek, WeeklyBoss (event def id), WeeklyBossName, WeeklyZone,
--   WeeklyMods ("Enraged,Warded"), WeeklyEndsAt (unix).
-- OnlineAction handled: GetWeekly. OnlineEvent fired: "Weekly" { Week, BossId, BossName, BossTitle, Zone, Level,
--   Mods = { { Id, Name, Glyph, Text } }, EndsAt, Claimed, Chest }, "WeeklyChest" { BossName, Gold, Items, Essence,
--   Materials }, "Toast".
-- API: WeeklyChallengeService.Current() -> (week, bossDefId?, mods), WeeklyChallengeService.Start().
-- Debug: SetWeek(week? | "+n" | "-n" | "clear") forces the week (Studio tests; returns the featured boss and mods).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Weekly = require(ReplicatedStorage.Shared.Online.WeeklyChallenge)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local OnlineNet = require(script.Parent.OnlineNet)
local EndgameData = require(script.Parent.EndgameData)

local Services = script.Parent.Parent
local getEvents = OnlineNet.Lazy("Online/WorldEventService")
local getWorld = OnlineNet.Lazy("Online/WorldService")
local getLoot = OnlineNet.Lazy("Online/LootService")
local getItems = OnlineNet.Lazy("Online/ItemService")
local getInventory = OnlineNet.Lazy("Online/InventoryService")
local getLoadout = OnlineNet.Lazy("Online/LoadoutService")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getCombat = OnlineNet.Lazy("CombatService")
local getStates = OnlineNet.Lazy("CharacterStateService")
local getTraining = OnlineNet.Lazy("TrainingService")
local getCraft = OnlineNet.Lazy("Online/CraftService")

local WeeklyChallengeService = {}

local WorldEvents: any = nil
local MobsData: any = nil
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Online.WorldEvents)
	WorldEvents = if ok then result else nil
	local okMobs, mobs = pcall(require, ReplicatedStorage.Shared.Trials.Mobs)
	MobsData = if okMobs then mobs else nil
end

local rng = Random.new()
local weekOverride: number? = nil
local featured: { Week: number, Boss: string?, Mods: { string } } = { Week = -1, Boss = nil, Mods = {} }
local live: { [Model]: { Mods: { [string]: boolean }, Uid: string, Thresholds: { number } } } = {}

local function call(module: any, name: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil
	end
	return pcall(module[name], ...)
end

local function bossIds(): { string }
	local list = {}
	if WorldEvents and type(WorldEvents.BossesByZone) == "table" then
		for _, ids in WorldEvents.BossesByZone do
			for _, id in ids do
				table.insert(list, id)
			end
		end
	end
	return list
end

local function currentWeek(): number
	return weekOverride or Weekly.WeekIndex()
end

local function refresh()
	local week = currentWeek()
	if featured.Week == week then
		return
	end
	local boss, mods = Weekly.Featured(week, bossIds())
	featured = { Week = week, Boss = boss, Mods = mods }
	local def = boss and WorldEvents and WorldEvents.Get(boss)
	ReplicatedStorage:SetAttribute("WeeklyWeek", week)
	ReplicatedStorage:SetAttribute("WeeklyBoss", boss)
	ReplicatedStorage:SetAttribute("WeeklyBossName", if def and def.Boss then def.Boss.Name else nil)
	ReplicatedStorage:SetAttribute("WeeklyZone", if def then def.Zone else nil)
	ReplicatedStorage:SetAttribute("WeeklyMods", table.concat(mods, ","))
	ReplicatedStorage:SetAttribute("WeeklyEndsAt", Weekly.WeekEnd(week))
end

function WeeklyChallengeService.Current(): (number, string?, { string })
	refresh()
	return featured.Week, featured.Boss, table.clone(featured.Mods)
end

local function view(player: Player): { [string]: any }
	refresh()
	local def = featured.Boss and WorldEvents and WorldEvents.Get(featured.Boss)
	local mods = {}
	for _, id in featured.Mods do
		local m = Weekly.Modifiers[id]
		if m then
			table.insert(mods, { Id = m.Id, Name = m.Name, Glyph = m.Glyph, Text = m.Text })
		end
	end
	local data = EndgameData.Weekly(player)
	return {
		Week = featured.Week,
		BossId = featured.Boss,
		BossName = if def and def.Boss then def.Boss.Name else nil,
		BossTitle = if def and def.Boss then def.Boss.Title else nil,
		Zone = if def then def.Zone else nil,
		Level = if def and def.Boss then def.Boss.Level else nil,
		Mods = mods,
		EndsAt = Weekly.WeekEnd(featured.Week),
		Claimed = data ~= nil and data.Week == featured.Week,
		Chest = { Items = Weekly.Chest.Items, MinRarity = Weekly.Chest.MinRarity, Essence = Weekly.Chest.Essence },
	}
end

local function publish(player: Player)
	OnlineNet.Fire(player, "Weekly", view(player))
end

----------------------------------------------------------------------------------------------------
-- Modifiers
----------------------------------------------------------------------------------------------------

local function rootPosition(model: Model): Vector3?
	local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

-- A mob id from the zone's camp pools (the adds a boss calls), checked against Shared/Trials/Mobs.
local function addPool(zoneId: string?): { string }
	local pool = {}
	local ok, zone = call(getWorld(), "GetZone", zoneId)
	if ok and type(zone) == "table" and type(zone.Camps) == "table" then
		for _, camp in zone.Camps do
			local mobs = type(camp) == "table" and type(camp.Def) == "table" and camp.Def.Mobs
			if type(mobs) == "table" then
				for k, v in mobs do
					local id = if type(k) == "string" then k
						elseif type(v) == "string" then v
						elseif type(v) == "table" then (v.Id or v.MobId or v[1])
						else nil
					if type(id) == "string" and MobsData and MobsData.Defs and MobsData.Defs[id] and not MobsData.Defs[id].Boss then
						table.insert(pool, id)
					end
				end
			end
		end
	end
	return pool
end

local function spawnAdds(model: Model, ev: any, count: number, maxAlive: number?)
	local events = getEvents()
	local at = rootPosition(model)
	if not events or not at or type(events.SpawnEventMob) ~= "function" then
		return
	end
	local pool = addPool(ev and ev.ZoneId)
	if #pool == 0 then
		return
	end
	if maxAlive then
		local alive = 0
		for m in (ev and ev.Mobs or {}) :: any do
			if typeof(m) == "Instance" and m ~= model and m.Parent and (m:GetAttribute("Health") or 0) > 0 then
				alive += 1
			end
		end
		count = math.min(count, maxAlive - alive)
	end
	local level = model:GetAttribute("MobLevel")
	for _ = 1, count do
		local angle = rng:NextNumber(0, math.pi * 2)
		local position = Vector3.new(at.X + math.cos(angle) * 9, at.Y, at.Z + math.sin(angle) * 9)
		local added = select(2, pcall(events.SpawnEventMob, ev.Uid, pool[rng:NextInteger(1, #pool)], position, {
			Level = if type(level) == "number" then level else nil,
			HealthMult = 1.5,
		}))
		if typeof(added) == "Instance" then
			added:SetAttribute("WeeklyAdd", true)
		end
	end
end

local function ward(model: Model, ev: any, mod: any)
	local states = getStates()
	if states and type(states.Apply) == "function" then
		pcall(states.Apply, model, "Invulnerable", mod.Duration)
	end
	model:SetAttribute("WeeklyWarded", true)
	task.delay(mod.Duration, function()
		if model.Parent then
			model:SetAttribute("WeeklyWarded", nil)
		end
	end)
	spawnAdds(model, ev, mod.WardAdds, nil)
end

local function onBossSpawned(defId: string, model: Model, ev: any)
	refresh()
	if defId ~= featured.Boss or #featured.Mods == 0 then
		return
	end
	local mods: { [string]: boolean } = {}
	for _, id in featured.Mods do
		mods[id] = true
	end
	model:SetAttribute("WeeklyMods", table.concat(featured.Mods, ","))
	local fortified = Weekly.Modifiers.Fortified
	if mods.Fortified then
		for _, key in { "BaseMaxHealth", "MaxHealth", "Health" } do
			local value = model:GetAttribute(key)
			if type(value) == "number" then
				model:SetAttribute(key, value * fortified.HealthMult)
			end
		end
	end
	local entry = { Mods = mods, Uid = ev and ev.Uid or "", Thresholds = table.clone(Weekly.Modifiers.Warded.Thresholds) :: { number } }
	live[model] = entry
	model.Destroying:Connect(function()
		live[model] = nil
	end)
	-- the zone hears about it
	local names = {}
	for _, id in featured.Mods do
		table.insert(names, Weekly.Modifiers[id].Name)
	end
	local zoneId = ev and ev.ZoneId
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("OnlineZone") == zoneId and player:GetAttribute("InWorld") == true then
			local data = EndgameData.Weekly(player)
			local bonus = if data and data.Week ~= featured.Week then " First kill this week: a bonus chest!" else ""
			OnlineNet.Toast(player, `★ Weekly Challenge: {model:GetAttribute("BossName") or model.Name} rises {table.concat(names, " + ")}.{bonus}`, "Info")
		end
	end
	-- Reinforced: adds on a clock while it lives
	if mods.Reinforced then
		local mod = Weekly.Modifiers.Reinforced
		task.spawn(function()
			while live[model] == entry and model.Parent and (model:GetAttribute("Health") or 0) > 0 do
				task.wait(mod.Interval)
				if live[model] ~= entry or not model.Parent or (model:GetAttribute("Health") or 0) <= 0 then
					break
				end
				if ev and ev.Phase == "Active" then
					spawnAdds(model, ev, mod.Count, mod.MaxAlive)
				end
			end
		end)
	end
	-- Warded: health thresholds
	if mods.Warded then
		local mod = Weekly.Modifiers.Warded
		local connection: RBXScriptConnection? = nil
		connection = model:GetAttributeChangedSignal("Health"):Connect(function()
			local health = model:GetAttribute("Health") or 0
			local maxHealth = math.max(model:GetAttribute("MaxHealth") or 1, 1)
			local fraction = health / maxHealth
			if health <= 0 or live[model] ~= entry then
				if connection then
					connection:Disconnect()
				end
				return
			end
			local nextAt = entry.Thresholds[1]
			if nextAt and fraction <= nextAt then
				table.remove(entry.Thresholds, 1)
				ward(model, ev, mod)
			end
		end)
	end
end

-- Enraged: the boss's hits x DamageMult (a pure multiplier among CombatService's DamageFilters)
local function enragedFilter(_target: Model, amount: number, source: Model?, _abilityId: string?): number
	if amount <= 0 or typeof(source) ~= "Instance" then
		return amount
	end
	local entry = live[source :: Model]
	if entry and entry.Mods.Enraged then
		return amount * Weekly.Modifiers.Enraged.DamageMult
	end
	return amount
end

----------------------------------------------------------------------------------------------------
-- The chest
----------------------------------------------------------------------------------------------------

local function grantMaterials(player: Player, count: number): number
	-- crafting materials: the Forge's shards (CraftService.AddShards) when it exists, else a profession service's grant
	local craft = getCraft()
	if craft and type(craft.AddShards) == "function" then
		local ok, added = pcall(craft.AddShards, player, { Dust = count, Shard = math.ceil(count / 2), Ember = math.floor(count / 3) })
		if ok and added ~= false then
			return count
		end
	end
	local online = Services:FindFirstChild("Online")
	for _, name in { "ProfessionService", "CraftingService" } do
		local module = online and online:FindFirstChild(name)
		if module and module:IsA("ModuleScript") then
			local ok, service = pcall(require, module)
			if ok and type(service) == "table" then
				for _, fn in { "GrantEndgameMaterials", "AddMaterial", "GiveMaterial", "GrantMaterial" } do
					if type(service[fn]) == "function" then
						local okGive = pcall(service[fn], player, "rift_shard", count)
						if okGive then
							return count
						end
					end
				end
			end
		end
	end
	return 0
end

local function onRewarded(player: Player, defId: string, _kind: string, _tierId: string, success: boolean, ev: any)
	refresh()
	if not success or defId ~= featured.Boss then
		return
	end
	local data = EndgameData.Weekly(player)
	if not data or data.Week == featured.Week then
		return
	end
	data.Week = featured.Week
	EndgameData.Dirty(player, true)
	local chest = Weekly.Chest
	local level = (ev and ev.Level) or 1
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local at = if root and root:IsA("BasePart") then root.Position - Vector3.new(0, root.Size.Y / 2 + 2, 0) else nil
	local gold = math.floor(chest.Gold * Leveling.Power(level))
	call(getInventory(), "AddGold", player, gold)
	local items = {}
	local okStats, stats = call(getGear(), "GetStats", player)
	local magicFind = if okStats and type(stats) == "table" then (stats.MagicFind or 0) else 0
	for i = 1, chest.Items do
		local ok, item = call(getItems(), "RollDrop", level, {
			MinRarity = chest.MinRarity,
			Boss = true,
			Elite = true,
			MagicFind = magicFind,
			ChampionId = player:GetAttribute("ChampionId"),
		})
		if ok and type(item) == "table" and at then
			local angle = i * 2.1
			call(getLoot(), "Drop", player, "Item", item, at + Vector3.new(math.cos(angle) * 3, 0, math.sin(angle) * 3))
			table.insert(items, item)
		end
	end
	call(getLoadout(), "AddEssence", player, chest.Essence)
	local materials = grantMaterials(player, chest.Materials)
	local def = WorldEvents and WorldEvents.Get(defId)
	local name = if def and def.Boss then def.Boss.Name else defId
	OnlineNet.Fire(player, "WeeklyChest", { BossName = name, Gold = gold, Items = items, Essence = chest.Essence, Materials = materials })
	OnlineNet.Toast(player, `★ Weekly Challenge chest: {name} falls! +{gold} gold, {#items} legendary prizes, {chest.Essence} Essence.`, "Loot")
	publish(player)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local started = false
function WeeklyChallengeService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()
	refresh()

	local events = getEvents()
	if events and type(events.MythBossSpawned) == "table" and type(events.Rewarded) == "table" then
		table.insert(events.MythBossSpawned, onBossSpawned)
		table.insert(events.Rewarded, onRewarded)
	else
		warn("[WeeklyChallengeService] WorldEventService hooks unavailable: no weekly modifiers / chest this session.")
	end
	local combat = getCombat()
	if combat and type(combat.DamageFilters) == "table" then
		table.insert(combat.DamageFilters, enragedFilter)
	end

	OnlineNet.On("GetWeekly", publish)

	-- the week rolls over on Monday 00:00 UTC
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 30 then
			acc = 0
			refresh()
		end
	end)

	local training = getTraining()
	if training and type(training.RegisterDebugCommand) == "function" then
		-- SetWeek(week? | "+n" | "-n" | "clear"): force the week index (Studio)
		training.RegisterDebugCommand("SetWeek", function(arg: any, _extra: any)
			if arg == nil or arg == "clear" or arg == "" then
				weekOverride = nil
			elseif type(arg) == "string" and string.match(arg, "^[%+%-]%d+$") then
				weekOverride = Weekly.WeekIndex() + (tonumber(arg) or 0)
			elseif tonumber(arg) then
				weekOverride = math.floor(tonumber(arg) :: number)
			end
			featured.Week = -1
			refresh()
			for _, player in Players:GetPlayers() do
				local data = EndgameData.Weekly(player)
				if data and weekOverride ~= nil and data.Week == featured.Week then
					data.Week = -1 -- a forced week is always unclaimed, so the chest can be tested
				end
				publish(player)
			end
			return `week {featured.Week}: {featured.Boss or "none"} [{table.concat(featured.Mods, ", ")}]`
		end)
	end
end

return WeeklyChallengeService
