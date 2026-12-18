-- Pantheon Online inventory (ONLINE.md "Items", "Server architecture"): the active character's bag (Config.Online.
-- BagSize = 40) and equipment (the 11 EquipSlots; a "Ring" item equips into Ring1 / Ring2), and the account-wide stash
-- (Config.Online.StashTabSize = 50 per tab). Only the server creates, moves or destroys items; every client argument is
-- validated here and the data lives in ProfileService's profile (Character.Bag / Equipment, Profile.Stash / Gold).
--
-- Duplicates: every item Guid in a loaded profile is registered with its owner; Give refuses an item whose Guid this
-- server has ever seen (held, given or salvaged: a duped or replayed item), and a profile that loads with a Guid another player here
-- already holds is reported (warn). Audit: every item move is appended to an in-memory ring (Config.Online.
-- AuditLogSize entries: { Time, UserId, Guid, Op, From?, To?, Detail? }) and printed in Studio when
-- Config.Online.AuditPrintInStudio.
-- Stash: OpenStash sends the stash and opens it for StashMove until the character changes. When WorldService has
-- NearStash(player) -> boolean, both actions also require it (the stash keeper / marker range lives there).
--
-- API (server):
--   InventoryService.Give(player, item) -> boolean       loot into the first free bag slot (false: not loaded, no
--                                                         active character, malformed item, duplicate Guid, bag full)
--   InventoryService.AddGold(player, amount) -> boolean   account gold (LootService gold piles); publishes
--   InventoryService.SpendGold(player, amount) -> boolean only when the player has it all (wave 2: VendorService)
--   InventoryService.TakeItem(player, bagIndex, op?) -> Item?   removes a bag item (sold; wave 2: VendorService)
--   InventoryService.GetEquipment(player) -> { [EquipSlot]: Item }   a copy of the active character's equipment
--   InventoryService.GetBag(player) -> { [index]: Item }  a copy of the active character's bag
--   InventoryService.FreeBagSlots(player) -> number
--   InventoryService.Publish(player)                      re-sends "Inventory"
--   InventoryService.Audit(guid?) -> { entry }            the log (one item's moves when guid is given), oldest first
--   InventoryService.EquipmentChanged                     Signal (player): equip / unequip and active-character change
-- OnlineAction handled: GetState, Equip(bagIndex, ringSlot?), Unequip(equipSlot), MoveItem(fromIndex, toIndex),
--   Salvage(bagIndex) (gold: Online/ItemService.SalvageValue, else Config.Online.SalvageGold), SortBag, OpenStash,
--   StashMove("BagToStash" | "StashToBag", index), DebugGrantItem(rarity?, slot?) (Studio only; Online/ItemService
--   .Grant(rarity, slot, level), else .RollDrop(level, { Slot }))
-- OnlineEvent fired: "Inventory" { BagSize, Bag, Equipment = { [slot] = Item }, Gold } on every change, and "Stash"
--   { Tabs, TabSize, Items } on open / change. Bag and Items are full-length arrays (BagSize / Tabs * TabSize) with
--   `false` in empty places: remotes can't carry arrays with nil holes, and `if item then` reads the same.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local OnlineNet = require(script.Parent.OnlineNet)

local settings = (Config :: any).Online
local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getTelemetry = OnlineNet.Lazy("Online/Telemetry") -- analytics (ONLINE.md "Launch readiness")
local getItemService = OnlineNet.Lazy("Online/ItemService")
local getWorldService = OnlineNet.Lazy("Online/WorldService")

local InventoryService = {}
InventoryService.EquipmentChanged = Signal.new() -- (player)
InventoryService.ItemGained = Signal.new() -- (player, item): an item entered the bag through Give (CraftService: wardrobe)
InventoryService.Salvaged = Signal.new() -- (player, item): an item was salvaged (CraftService: materials)

local BAG_SIZE = settings.BagSize
local TAB_SIZE = settings.StashTabSize

local EQUIP_SLOTS = { "Weapon", "Offhand", "Helm", "Chest", "Gloves", "Boots", "Belt", "Amulet", "Ring1", "Ring2", "Relic" }
local RARITIES = { "Common", "Magic", "Rare", "Legendary", "Set", "Mythic" }
local SLOT_ORDER: { [string]: number } = {}
for i, slot in EQUIP_SLOTS do
	SLOT_ORDER[slot] = i
end
SLOT_ORDER.Ring = SLOT_ORDER.Ring1
local RARITY_RANK: { [string]: number } = {}
for i, rarity in RARITIES do
	RARITY_RANK[rarity] = i
end

local started = false
local guidOwner: { [string]: number } = {} -- Guid -> UserId (every item in a loaded profile on this server)
local guidSeen: { [string]: boolean } = {} -- every Guid this server has seen (salvaged ones too): Give never reuses one
local stashOpen: { [Player]: boolean } = {}
local audit: { any } = {}
local auditHead = 0 -- ring buffer: index of the newest entry
local auditCount = 0

-- Helpers ----------------------------------------------------------------------------------------------------

local function log(player: Player?, guid: string, op: string, from: any?, to: any?, detail: any?)
	local entry = {
		Time = os.time(),
		UserId = if player then player.UserId else 0,
		Guid = guid,
		Op = op,
		From = from,
		To = to,
		Detail = detail,
	}
	local size = settings.AuditLogSize or 500
	auditHead = auditHead % size + 1
	audit[auditHead] = entry
	auditCount = math.min(auditCount + 1, size)
	if OnlineNet.IsStudio and settings.AuditPrintInStudio then
		print(`[Inventory] {if player then player.Name else "?"} {op} {guid} {tostring(from)} -> {tostring(to)}{if detail then " " .. tostring(detail) else ""}`)
	end
end

function InventoryService.Audit(guid: string?): { any }
	local size = settings.AuditLogSize or 500
	local out = {}
	for i = auditCount - 1, 0, -1 do
		local index = (auditHead - 1 - i) % size + 1
		local entry = audit[index]
		if entry and (guid == nil or entry.Guid == guid) then
			table.insert(out, table.clone(entry))
		end
	end
	return out
end

local function profileService(): any
	return getProfileService()
end

-- (profile, character) for a loaded player with an active character, or nil.
local function state(player: Player): (any, any)
	local ps = profileService()
	if not (ps and ps.IsLoaded(player)) then
		return nil, nil
	end
	local profile = ps.Get(player)
	local character = ps.Active(player)
	return profile, character
end

local function markDirty(player: Player)
	local ps = profileService()
	if ps then
		ps.MarkDirty(player)
	end
end

local function fits(itemSlot: string, equipSlot: string): boolean
	if itemSlot == "Ring" then
		return equipSlot == "Ring1" or equipSlot == "Ring2"
	end
	return itemSlot == equipSlot and SLOT_ORDER[equipSlot] ~= nil
end

local function denseArray(map: { [number]: any }, size: number): { any }
	local out = table.create(size, false)
	for index, item in map do
		if index >= 1 and index <= size then
			out[index] = item
		end
	end
	return out
end

local function firstFree(map: { [number]: any }, size: number): number?
	for index = 1, size do
		if not map[index] then
			return index
		end
	end
	return nil
end

local function forEachItem(profile: any, fn: (any) -> ())
	for _, character in profile.Characters do
		for _, item in character.Bag do
			fn(item)
		end
		for _, item in character.Equipment do
			fn(item)
		end
	end
	for _, item in profile.Stash.Items do
		fn(item)
	end
end

local function registerProfile(player: Player, profile: any)
	forEachItem(profile, function(item)
		guidSeen[item.Guid] = true
		local owner = guidOwner[item.Guid]
		if owner and owner ~= player.UserId then
			warn(`[InventoryService] Item {item.Guid} is held by both user {owner} and {player.Name} ({player.UserId}): possible dupe.`)
			log(player, item.Guid, "DupeSeen", owner, player.UserId)
		else
			guidOwner[item.Guid] = player.UserId
		end
	end)
end

local function unregisterUser(userId: number)
	for guid, owner in guidOwner do
		if owner == userId then
			guidOwner[guid] = nil
		end
	end
end

-- Events -----------------------------------------------------------------------------------------------------

function InventoryService.Publish(player: Player)
	local profile, character = state(player)
	if not (profile and character) then
		return
	end
	local equipment = {}
	for slot, item in character.Equipment do
		equipment[slot] = item
	end
	OnlineNet.Fire(player, "Inventory", {
		BagSize = BAG_SIZE,
		Bag = denseArray(character.Bag, BAG_SIZE),
		Equipment = equipment,
		Gold = profile.Gold,
	})
end

local function publishStash(player: Player)
	local profile = state(player)
	if not profile then
		return
	end
	local tabs = profile.Stash.Tabs
	OnlineNet.Fire(player, "Stash", {
		Tabs = tabs,
		TabSize = TAB_SIZE,
		Items = denseArray(profile.Stash.Items, tabs * TAB_SIZE),
	})
end

local function changed(player: Player, equipment: boolean?)
	markDirty(player)
	InventoryService.Publish(player)
	if equipment then
		InventoryService.EquipmentChanged:Fire(player)
	end
end

-- Server API -------------------------------------------------------------------------------------------------

function InventoryService.Give(player: Player, item: any): boolean
	local profile, character = state(player)
	if not (profile and character) then
		return false
	end
	local ps = profileService()
	local clean = ps and ps.SanitizeItem(item)
	if not clean then
		warn(`[InventoryService] Give: malformed item for {player.Name}.`)
		return false
	end
	if guidOwner[clean.Guid] or guidSeen[clean.Guid] then
		warn(`[InventoryService] Give: duplicate Guid {clean.Guid} refused for {player.Name}.`)
		log(player, clean.Guid, "GiveRefusedDuplicate")
		return false
	end
	local index = firstFree(character.Bag, BAG_SIZE)
	if not index then
		return false
	end
	character.Bag[index] = clean
	guidOwner[clean.Guid] = player.UserId
	guidSeen[clean.Guid] = true
	log(player, clean.Guid, "Give", "Loot", "Bag:" .. index, clean.Rarity .. " " .. clean.Base)
	changed(player)
	InventoryService.ItemGained:Fire(player, clean)
	return true
end

function InventoryService.AddGold(player: Player, amount: number): boolean
	local profile = state(player)
	if not profile or not OnlineNet.IsNumber(amount, 0) then
		return false
	end
	local before = profile.Gold
	profile.Gold = math.min(profile.Gold + math.floor(amount), settings.MaxGold)
	changed(player)
	local telemetry = getTelemetry()
	if telemetry then
		pcall(telemetry.Gold, player, "Source", profile.Gold - before, profile.Gold)
	end
	return true
end

-- (wave 2, VendorService) Takes `amount` gold if the player has it all; false changes nothing.
function InventoryService.SpendGold(player: Player, amount: number): boolean
	local profile = state(player)
	if not profile or not OnlineNet.IsNumber(amount, 0) then
		return false
	end
	local cost = math.floor(amount)
	if (profile.Gold or 0) < cost then
		return false
	end
	profile.Gold -= cost
	changed(player)
	local telemetry = getTelemetry()
	if telemetry then
		pcall(telemetry.Gold, player, "Sink", cost, profile.Gold)
	end
	return true
end

-- (wave 2, VendorService) Removes the item at bagIndex from the bag (sold to a vendor) and returns it; `op` names
-- the move in the audit log. The Guid stays "seen": anything given back later needs a new Guid.
function InventoryService.TakeItem(player: Player, bagIndex: number, op: string?): any?
	local _, character = state(player)
	if not character or not OnlineNet.IsInt(bagIndex, 1, BAG_SIZE) then
		return nil
	end
	local item = character.Bag[bagIndex]
	if not item then
		return nil
	end
	character.Bag[bagIndex] = nil
	guidOwner[item.Guid] = nil
	log(player, item.Guid, op or "Take", "Bag:" .. bagIndex, "Vendor")
	changed(player)
	return item
end

function InventoryService.GetEquipment(player: Player): { [string]: any }
	local _, character = state(player)
	return if character then table.clone(character.Equipment) else {}
end

function InventoryService.GetBag(player: Player): { [number]: any }
	local _, character = state(player)
	return if character then table.clone(character.Bag) else {}
end

function InventoryService.FreeBagSlots(player: Player): number
	local _, character = state(player)
	if not character then
		return 0
	end
	local free = 0
	for index = 1, BAG_SIZE do
		if not character.Bag[index] then
			free += 1
		end
	end
	return free
end

-- Actions ----------------------------------------------------------------------------------------------------

local function onEquip(player: Player, bagIndex: any, ringSlot: any)
	local _, character = state(player)
	if not character or not OnlineNet.IsInt(bagIndex, 1, BAG_SIZE) then
		return
	end
	if ringSlot ~= nil and ringSlot ~= "Ring1" and ringSlot ~= "Ring2" then
		return
	end
	local item = character.Bag[bagIndex]
	if not item then
		return
	end
	local target: string
	if item.Slot == "Ring" then
		if ringSlot then
			target = ringSlot
		elseif not character.Equipment.Ring1 then
			target = "Ring1"
		elseif not character.Equipment.Ring2 then
			target = "Ring2"
		else
			target = "Ring1"
		end
	else
		target = item.Slot
	end
	if not fits(item.Slot, target) then
		return
	end
	local previous = character.Equipment[target]
	character.Equipment[target] = item
	character.Bag[bagIndex] = previous -- swap (nil when the slot was empty)
	log(player, item.Guid, "Equip", "Bag:" .. bagIndex, "Equip:" .. target)
	if previous then
		log(player, previous.Guid, "Unequip", "Equip:" .. target, "Bag:" .. bagIndex)
	end
	changed(player, true)
end

local function onUnequip(player: Player, equipSlot: any)
	local _, character = state(player)
	if not character or not OnlineNet.IsString(equipSlot, 16) or not SLOT_ORDER[equipSlot] or equipSlot == "Ring" then
		return
	end
	local item = character.Equipment[equipSlot]
	if not item then
		return
	end
	local index = firstFree(character.Bag, BAG_SIZE)
	if not index then
		OnlineNet.Toast(player, "Your bag is full.", "Warn")
		return
	end
	character.Equipment[equipSlot] = nil
	character.Bag[index] = item
	log(player, item.Guid, "Unequip", "Equip:" .. equipSlot, "Bag:" .. index)
	changed(player, true)
end

local function onMoveItem(player: Player, fromIndex: any, toIndex: any)
	local _, character = state(player)
	if not character or not OnlineNet.IsInt(fromIndex, 1, BAG_SIZE) or not OnlineNet.IsInt(toIndex, 1, BAG_SIZE) then
		return
	end
	if fromIndex == toIndex then
		return
	end
	local item = character.Bag[fromIndex]
	if not item then
		return
	end
	local other = character.Bag[toIndex]
	character.Bag[toIndex] = item
	character.Bag[fromIndex] = other
	log(player, item.Guid, "Move", "Bag:" .. fromIndex, "Bag:" .. toIndex)
	if other then
		log(player, other.Guid, "Move", "Bag:" .. toIndex, "Bag:" .. fromIndex)
	end
	changed(player)
end

local function salvageValue(item: any): number
	local items = getItemService()
	if items and type(items.SalvageValue) == "function" then
		local ok, value = pcall(items.SalvageValue, item)
		if ok and OnlineNet.IsNumber(value, 0) then
			return math.floor(value)
		end
	end
	local base = settings.SalvageGold[item.Rarity] or 1
	return math.max(math.floor(base * (1 + settings.SalvageLevelScale * (item.ItemLevel - 1))), 1)
end

local function onSalvage(player: Player, bagIndex: any)
	local profile, character = state(player)
	if not character or not OnlineNet.IsInt(bagIndex, 1, BAG_SIZE) then
		return
	end
	local item = character.Bag[bagIndex]
	if not item then
		return
	end
	local gold = salvageValue(item)
	character.Bag[bagIndex] = nil
	guidOwner[item.Guid] = nil
	profile.Gold = math.min(profile.Gold + gold, settings.MaxGold)
	log(player, item.Guid, "Salvage", "Bag:" .. bagIndex, "Gold", gold)
	changed(player)
	InventoryService.Salvaged:Fire(player, item)
end

local function onSortBag(player: Player)
	local _, character = state(player)
	if not character then
		return
	end
	local items = {}
	for _, item in character.Bag do
		table.insert(items, item)
	end
	table.sort(items, function(a, b)
		local sa, sb = SLOT_ORDER[a.Slot] or 99, SLOT_ORDER[b.Slot] or 99
		if sa ~= sb then
			return sa < sb
		end
		local ra, rb = RARITY_RANK[a.Rarity] or 0, RARITY_RANK[b.Rarity] or 0
		if ra ~= rb then
			return ra > rb
		end
		if a.ItemLevel ~= b.ItemLevel then
			return a.ItemLevel > b.ItemLevel
		end
		if a.Base ~= b.Base then
			return a.Base < b.Base
		end
		return a.Guid < b.Guid
	end)
	table.clear(character.Bag)
	for index, item in items do
		character.Bag[index] = item
	end
	log(player, "*", "SortBag", nil, nil, #items)
	changed(player)
end

local function nearStash(player: Player): boolean
	local world = getWorldService()
	if world and type(world.NearStash) == "function" then
		local ok, near = pcall(world.NearStash, player)
		return ok and near == true
	end
	return true
end

local function onOpenStash(player: Player)
	local profile = state(player)
	if not profile then
		return
	end
	if not nearStash(player) then
		OnlineNet.Toast(player, "You need to be at a stash.", "Warn")
		return
	end
	stashOpen[player] = true
	publishStash(player)
end

local function onStashMove(player: Player, direction: any, index: any)
	local profile, character = state(player)
	if not (profile and character) or not stashOpen[player] then
		return
	end
	if not nearStash(player) then
		stashOpen[player] = nil
		return
	end
	local stash = profile.Stash
	local stashSize = stash.Tabs * TAB_SIZE
	if direction == "BagToStash" then
		if not OnlineNet.IsInt(index, 1, BAG_SIZE) then
			return
		end
		local item = character.Bag[index]
		if not item then
			return
		end
		local free = firstFree(stash.Items, stashSize)
		if not free then
			OnlineNet.Toast(player, "Your stash is full.", "Warn")
			return
		end
		character.Bag[index] = nil
		stash.Items[free] = item
		log(player, item.Guid, "Stash", "Bag:" .. index, "Stash:" .. free)
	elseif direction == "StashToBag" then
		if not OnlineNet.IsInt(index, 1, stashSize) then
			return
		end
		local item = stash.Items[index]
		if not item then
			return
		end
		local free = firstFree(character.Bag, BAG_SIZE)
		if not free then
			OnlineNet.Toast(player, "Your bag is full.", "Warn")
			return
		end
		stash.Items[index] = nil
		character.Bag[free] = item
		log(player, item.Guid, "Unstash", "Stash:" .. index, "Bag:" .. free)
	else
		return
	end
	changed(player)
	publishStash(player)
end

local function onDebugGrantItem(player: Player, rarity: any, slot: any)
	if not OnlineNet.IsStudio then
		return
	end
	local _, character = state(player)
	if not character then
		OnlineNet.Toast(player, "Enter the world with a character first.", "Warn")
		return
	end
	if rarity ~= nil and not OnlineNet.IsOneOf(rarity, RARITIES) then
		return
	end
	if slot ~= nil and not (OnlineNet.IsString(slot, 16) and (SLOT_ORDER[slot] or slot == "Ring")) then
		return
	end
	if slot == "Ring1" or slot == "Ring2" then
		slot = "Ring"
	end
	local items = getItemService()
	local ok, item
	if items and type(items.Grant) == "function" then
		ok, item = pcall(items.Grant, rarity, slot, character.Level, { AllowMythic = true, ChampionId = character.ChampionId })
	elseif items and type(items.RollDrop) == "function" then
		ok, item = pcall(items.RollDrop, character.Level, { Slot = slot, ChampionId = character.ChampionId })
	else
		OnlineNet.Toast(player, "ItemService isn't available.", "Warn")
		return
	end
	if not ok then
		warn(`[InventoryService] DebugGrantItem: item roll failed: {item}`)
		return
	end
	if not item then
		OnlineNet.Toast(player, "Nothing rolled.", "Warn")
	elseif not InventoryService.Give(player, item) then
		OnlineNet.Toast(player, "Couldn't add the item (bag full?).", "Warn")
	end
end

-- Start ------------------------------------------------------------------------------------------------------

function InventoryService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()
	local ps = profileService()
	if not ps then
		warn("[InventoryService] ProfileService unavailable; the inventory is off this session.")
		return
	end

	OnlineNet.On("GetState", InventoryService.Publish)
	OnlineNet.On("Equip", onEquip)
	OnlineNet.On("Unequip", onUnequip)
	OnlineNet.On("MoveItem", onMoveItem)
	OnlineNet.On("Salvage", onSalvage)
	OnlineNet.On("SortBag", onSortBag)
	OnlineNet.On("OpenStash", onOpenStash)
	OnlineNet.On("StashMove", onStashMove)
	OnlineNet.On("DebugGrantItem", onDebugGrantItem)

	ps.Loaded:Connect(function(player, profile)
		registerProfile(player, profile)
	end)
	for _, player in Players:GetPlayers() do
		local profile = ps.IsLoaded(player) and ps.Get(player)
		if profile then
			registerProfile(player, profile)
		end
	end
	ps.ActiveChanged:Connect(function(player)
		stashOpen[player] = nil
		InventoryService.Publish(player)
		InventoryService.EquipmentChanged:Fire(player)
	end)
	ps.CharacterDeleted:Connect(function(player, slot, character)
		local function drop(item)
			if guidOwner[item.Guid] == player.UserId then
				guidOwner[item.Guid] = nil
			end
			log(player, item.Guid, "DeletedWithCharacter", "Slot:" .. tostring(slot), nil)
		end
		for _, item in character.Bag do
			drop(item)
		end
		for _, item in character.Equipment do
			drop(item)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		stashOpen[player] = nil
		local userId = player.UserId
		task.delay(1, function()
			-- after ProfileService's deferred release has taken its snapshot; a rejoin re-registers on Loaded
			if not Players:GetPlayerByUserId(userId) then
				unregisterUser(userId)
			end
		end)
	end)
end

return InventoryService
