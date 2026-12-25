-- Pantheon Online vanity cosmetics and Ambrosia, the premium currency (definitions: Shared/Online/Cosmetics).
-- Cosmetics are looks only: wings and capes, auras, weapon trails, footsteps. Nothing here changes power.
--
-- Saved account-wide in profile.Cosmetics (ProfileService keeps it as an opaque table):
--   { Ambrosia = n, Owned = { [cosmeticId] = true }, Equipped = { [slot] = cosmeticId },
--     Receipts = { [purchaseId] = unix time }, ReceiptOrder = { purchaseId } (the last RECEIPTS_KEPT),
--     Bought = total Ambrosia bought, Spent = total Ambrosia spent }
--
-- Robux purchases. Ambrosia bundles are developer products (Cosmetics.Bundles[i].ProductId). This service owns
-- MarketplaceService.ProcessReceipt (the only one in the game): it waits for the buyer's profile, refuses
-- (NotProcessedYet: Roblox retries later) when the profile can't be saved this session, treats a purchase id already
-- in Receipts as granted, otherwise adds the Ambrosia, records the receipt and returns PurchaseGranted only after
-- ProfileService.SaveNow lands; a failed save rolls the grant back and returns NotProcessedYet. Spending is refused
-- while a receipt is being saved.
-- OnlineAction BuyBundle(bundleId): prompts that product (server-side PromptProductPurchase). A bundle with
-- ProductId 0 (not created on Roblox yet) is granted for free in Studio, as a test purchase, and refused live.
--
-- Shop. BuyCosmetic(cosmeticId): Cost.Ambrosia (today's featured items at Cosmetics.FeaturedDiscount off) or
-- Cost.Gold (InventoryService.SpendGold). Unlock.Kind "Achievement" cosmetics are never sold: they are granted when
-- AchievementService.Unlocked fires for that achievement and, at load, for achievements the hero already has.
-- EquipCosmetic(slot, cosmeticId | ""): wear an owned cosmetic, or take the slot off.
--
-- Every player's equipped set is mirrored to player attributes Cos_Back, Cos_Aura, Cos_Trail, Cos_Steps (cosmetic
-- ids, or nil) so every client's CosmeticFx draws it on that hero.
--
-- API:
--   CosmeticService.Grant(player, cosmeticId, source?) -> boolean   (false: unknown or already owned)
--   CosmeticService.Owns(player, cosmeticId) -> boolean
--   CosmeticService.Ambrosia(player) -> number
--   CosmeticService.Publish(player)        CosmeticService.Start()
-- OnlineAction handled: GetState / GetCosmetics, BuyCosmetic(id), EquipCosmetic(slot, id | ""), BuyBundle(bundleId).
--   Studio only: DebugGrantAmbrosia(n), DebugGrantCosmetic(id | "all").
-- OnlineEvent fired: "Cosmetics" { Ambrosia, Owned = { id }, Equipped = { [slot] = id }, Day, Featured = { id } } on
--   load and every change; "CosmeticGranted" { Id, Source }; "AmbrosiaGranted" { Amount, Bundle }; "Toast".
-- Debug (TrainingService.RegisterDebugCommand): GrantAmbrosia(playerName?, n), GrantCosmetic(playerName?, id | "all"),
--   EquipCosmetic(playerName?, slot, id), SimulateReceipt(playerName?, bundleId, purchaseId) (the real receipt path).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MarketplaceService = game:GetService("MarketplaceService")

local Cosmetics = require(ReplicatedStorage.Shared.Online.Cosmetics)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getAchievementService = OnlineNet.Lazy("Online/AchievementService")
local getTrainingService = OnlineNet.Lazy("TrainingService")

local CosmeticService = {}

local MAX_AMBROSIA = 1e9
local RECEIPTS_KEPT = 200
local PROFILE_WAIT = 20 -- s a receipt waits for the buyer's profile to load before Roblox retries it later
local ACTION_COOLDOWN = 0.4

local started = false
local pendingReceipt: { [Player]: number } = {}
local lastAction: { [Player]: number } = {}
local cleaned: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any -- profile.Cosmetics tables sanitized

----------------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------------

local function int(v: any, lo: number, hi: number): number
	local n = tonumber(v)
	if not n or n ~= n then
		return lo
	end
	return math.clamp(math.floor(n), lo, hi)
end

-- The player's profile.Cosmetics, sanitized in place (nil before the profile loads).
local function stateOf(player: Player): any
	local profiles = getProfileService()
	if not profiles then
		return nil
	end
	local ok, profile = pcall(profiles.Get, player)
	if not ok or type(profile) ~= "table" then
		return nil
	end
	local c = profile.Cosmetics
	if type(c) ~= "table" then
		c = {}
		profile.Cosmetics = c
	end
	if not cleaned[c] then
		cleaned[c] = true
		c.Ambrosia = int(c.Ambrosia, 0, MAX_AMBROSIA)
		c.Bought = int(c.Bought, 0, MAX_AMBROSIA)
		c.Spent = int(c.Spent, 0, MAX_AMBROSIA)
		local owned = {}
		if type(c.Owned) == "table" then
			for id, v in c.Owned do
				if type(id) == "string" and v == true then
					owned[id] = true -- unknown ids are kept: a cosmetic renamed later can be migrated
				end
			end
		end
		c.Owned = owned
		local equipped = {}
		if type(c.Equipped) == "table" then
			for slot, id in c.Equipped do
				local def = Cosmetics.Get(id)
				if def and def.Slot == slot and owned[id] then
					equipped[slot] = id
				end
			end
		end
		c.Equipped = equipped
		local receipts, order = {}, {}
		if type(c.ReceiptOrder) == "table" then
			for _, purchaseId in c.ReceiptOrder do
				if type(purchaseId) == "string" and not receipts[purchaseId] then
					receipts[purchaseId] = type(c.Receipts) == "table" and tonumber(c.Receipts[purchaseId]) or os.time()
					table.insert(order, purchaseId)
				end
			end
		end
		c.Receipts, c.ReceiptOrder = receipts, order
	end
	return c
end

local function markDirty(player: Player, soon: boolean?)
	local profiles = getProfileService()
	if profiles then
		pcall(profiles.MarkDirty, player)
		if soon then
			pcall(profiles.SaveSoon, player)
		end
	end
end

local function mirror(player: Player, c: any)
	for _, slot in Cosmetics.Slots do
		local id = c and c.Equipped[slot] or nil
		if player:GetAttribute("Cos_" .. slot) ~= id then
			player:SetAttribute("Cos_" .. slot, id)
		end
	end
end

function CosmeticService.Publish(player: Player)
	local c = stateOf(player)
	if not c then
		return
	end
	local owned = {}
	for _, def in Cosmetics.List() do
		if c.Owned[def.Id] then
			table.insert(owned, def.Id)
		end
	end
	local day = Cosmetics.Day()
	OnlineNet.Fire(player, "Cosmetics", {
		Ambrosia = c.Ambrosia,
		Owned = owned,
		Equipped = table.clone(c.Equipped),
		Day = day,
		Featured = Cosmetics.Featured(day),
	})
	mirror(player, c)
end

function CosmeticService.Owns(player: Player, id: string): boolean
	local c = stateOf(player)
	return c ~= nil and c.Owned[id] == true
end

function CosmeticService.Ambrosia(player: Player): number
	local c = stateOf(player)
	return c and c.Ambrosia or 0
end

function CosmeticService.Grant(player: Player, id: any, source: string?): boolean
	local def = Cosmetics.Get(id)
	local c = stateOf(player)
	if not def or not c or c.Owned[def.Id] then
		return false
	end
	c.Owned[def.Id] = true
	if not c.Equipped[def.Slot] then
		c.Equipped[def.Slot] = def.Id -- the first of a slot goes straight on
	end
	markDirty(player, true)
	CosmeticService.Publish(player)
	OnlineNet.Fire(player, "CosmeticGranted", { Id = def.Id, Source = source or "Unknown" })
	return true
end

-- Spends Ambrosia for another service's purchase (BattlePassService's premium track). Refused while a receipt is
-- being saved, or when the balance is short (fires "CosmeticsNeedAmbrosia" so the shop offers bundles). True when
-- spent (saved soon, "Cosmetics" re-sent).
function CosmeticService.SpendAmbrosia(player: Player, amount: number, _reason: string?): boolean
	local c = stateOf(player)
	if not c or not OnlineNet.IsInt(amount, 1, MAX_AMBROSIA) or pendingReceipt[player] then
		return false
	end
	if c.Ambrosia < amount then
		OnlineNet.Fire(player, "CosmeticsNeedAmbrosia", { Need = amount - c.Ambrosia })
		return false
	end
	c.Ambrosia -= amount
	c.Spent = math.min(c.Spent + amount, MAX_AMBROSIA)
	markDirty(player, true)
	CosmeticService.Publish(player)
	return true
end

local function grantEarned(player: Player)
	local achievements = getAchievementService()
	if not achievements or type(achievements.Has) ~= "function" then
		return
	end
	for _, def in Cosmetics.List() do
		local unlock = def.Unlock
		if unlock and unlock.Kind == "Achievement" and not CosmeticService.Owns(player, def.Id) then
			local ok, has = pcall(achievements.Has, player, unlock.Achievement)
			if ok and has then
				CosmeticService.Grant(player, def.Id, "Achievement")
			end
		end
	end
end

local function throttled(player: Player): boolean
	local now = os.clock()
	if now - (lastAction[player] or -math.huge) < ACTION_COOLDOWN then
		return true
	end
	lastAction[player] = now
	return false
end

----------------------------------------------------------------------------------------------------
-- Shop
----------------------------------------------------------------------------------------------------

-- Telemetry's Shop funnel (Open 1, Preview 2 from the client; Purchase attempt 3, Purchased 4 here)
local function shopFunnel(player: Player, step: number)
	pcall(function()
		require(script.Parent.Telemetry).Funnel(player, "Shop", step)
	end)
end

local function buyCosmetic(player: Player, id: any)
	if throttled(player) then
		return
	end
	local def = OnlineNet.IsString(id, 64) and Cosmetics.Get(id)
	local c = stateOf(player)
	if not def or not c then
		return
	end
	shopFunnel(player, 3)
	if c.Owned[def.Id] then
		OnlineNet.Toast(player, `You already own {def.Name}.`, "Warn")
		return
	end
	local currency, amount = Cosmetics.Price(def, Cosmetics.Day())
	if not currency then
		OnlineNet.Toast(player, `{def.Name} can't be bought. {Cosmetics.SourceText(def)}`, "Warn")
		return
	end
	if currency == "Ambrosia" then
		if pendingReceipt[player] then
			OnlineNet.Toast(player, "A purchase is still being saved. Try again in a moment.", "Warn")
			return
		end
		if c.Ambrosia < amount then
			OnlineNet.Toast(player, `Not enough Ambrosia ({amount} needed).`, "Warn")
			OnlineNet.Fire(player, "CosmeticsNeedAmbrosia", { Need = amount - c.Ambrosia })
			return
		end
		c.Ambrosia -= amount
		c.Spent = math.min(c.Spent + amount, MAX_AMBROSIA)
	else
		local inventory = getInventoryService()
		if not inventory or type(inventory.SpendGold) ~= "function" or not inventory.SpendGold(player, amount) then
			OnlineNet.Toast(player, "Not enough gold.", "Warn")
			return
		end
	end
	if CosmeticService.Grant(player, def.Id, "Shop") then
		shopFunnel(player, 4)
	end
	OnlineNet.Toast(player, `{def.Name} is yours!`, "Success")
end

local function equipCosmetic(player: Player, slot: any, id: any)
	local c = stateOf(player)
	if not c or not OnlineNet.IsString(slot, 16) or not table.find(Cosmetics.Slots, slot) then
		return
	end
	if id == "" or id == nil then
		c.Equipped[slot] = nil
	else
		local def = OnlineNet.IsString(id, 64) and Cosmetics.Get(id)
		if not def or def.Slot ~= slot or not c.Owned[def.Id] then
			return
		end
		c.Equipped[slot] = def.Id
	end
	markDirty(player)
	CosmeticService.Publish(player)
end

----------------------------------------------------------------------------------------------------
-- Ambrosia (Robux)
----------------------------------------------------------------------------------------------------

local function addAmbrosia(c: any, amount: number)
	c.Ambrosia = math.min(c.Ambrosia + amount, MAX_AMBROSIA)
	c.Bought = math.min(c.Bought + amount, MAX_AMBROSIA)
end

local function announceBundle(player: Player, bundle: any, amount: number)
	CosmeticService.Publish(player)
	OnlineNet.Fire(player, "AmbrosiaGranted", { Amount = amount, Bundle = bundle.Id })
	OnlineNet.Toast(player, `+{amount} Ambrosia. Thank you for supporting Pantheon!`, "Success")
end

-- Grants one Robux receipt exactly once (see the header). Yields.
local function grantReceipt(player: Player, bundle: any, purchaseId: string): Enum.ProductPurchaseDecision
	local profiles = getProfileService()
	if not profiles then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local waited = 0
	while player.Parent and not profiles.IsLoaded(player) and waited < PROFILE_WAIT do
		waited += task.wait(0.5)
	end
	if not player.Parent or not profiles.CanSave(player) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local c = stateOf(player)
	if not c then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if c.Receipts[purchaseId] then
		return Enum.ProductPurchaseDecision.PurchaseGranted -- granted before (the answer never reached Roblox)
	end
	while pendingReceipt[player] do
		task.wait(0.2) -- one receipt at a time per player
	end
	if c.Receipts[purchaseId] then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	local amount = bundle.Ambrosia + bundle.Bonus
	pendingReceipt[player] = 1
	addAmbrosia(c, amount)
	c.Receipts[purchaseId] = os.time()
	table.insert(c.ReceiptOrder, purchaseId)
	while #c.ReceiptOrder > RECEIPTS_KEPT do
		local old = table.remove(c.ReceiptOrder, 1)
		c.Receipts[old] = nil
	end
	local ok, saved = pcall(profiles.SaveNow, player)
	pendingReceipt[player] = nil
	if not ok or not saved then
		-- roll back so Roblox's retry grants it exactly once
		c.Ambrosia = math.max(c.Ambrosia - amount, 0)
		c.Bought = math.max(c.Bought - amount, 0)
		c.Receipts[purchaseId] = nil
		local at = table.find(c.ReceiptOrder, purchaseId)
		if at then
			table.remove(c.ReceiptOrder, at)
		end
		warn(`[CosmeticService] Couldn't save {player.Name}'s purchase {purchaseId}; Roblox will retry it.`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	announceBundle(player, bundle, amount)
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

local function processReceipt(info: any): Enum.ProductPurchaseDecision
	local player = Players:GetPlayerByUserId(info.PlayerId)
	local bundle = Cosmetics.BundleByProduct(info.ProductId)
	if not bundle then
		warn(`[CosmeticService] Receipt for unknown product {info.ProductId}; left for a later retry.`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if not player then
		return Enum.ProductPurchaseDecision.NotProcessedYet -- granted when they next join (Roblox retries)
	end
	return grantReceipt(player, bundle, tostring(info.PurchaseId))
end

local function buyBundle(player: Player, bundleId: any)
	if throttled(player) then
		return
	end
	local bundle = OnlineNet.IsString(bundleId, 32) and Cosmetics.Bundle(bundleId)
	if not bundle then
		return
	end
	shopFunnel(player, 3)
	if type(bundle.ProductId) == "number" and bundle.ProductId > 0 then
		local ok, err = pcall(MarketplaceService.PromptProductPurchase, MarketplaceService, player, bundle.ProductId)
		if not ok then
			warn(`[CosmeticService] PromptProductPurchase failed: {err}`)
		end
		return
	end
	if OnlineNet.IsStudio then
		-- not created on Roblox yet: a free Studio test purchase
		local c = stateOf(player)
		if c then
			local amount = bundle.Ambrosia + bundle.Bonus
			addAmbrosia(c, amount)
			markDirty(player)
			announceBundle(player, bundle, amount)
		end
		return
	end
	OnlineNet.Toast(player, "That bundle isn't on sale yet.", "Warn")
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

local function debugAmbrosia(player: Player, n: any): number
	local c = stateOf(player)
	if not c then
		return 0
	end
	c.Ambrosia = int(c.Ambrosia + (tonumber(n) or 1000), 0, MAX_AMBROSIA)
	markDirty(player)
	CosmeticService.Publish(player)
	return c.Ambrosia
end

local function debugCosmetic(player: Player, id: any): number
	local n = 0
	if id == nil or id == "all" or id == "" then
		for _, def in Cosmetics.List() do
			if CosmeticService.Grant(player, def.Id, "Debug") then
				n += 1
			end
		end
	elseif CosmeticService.Grant(player, id, "Debug") then
		n = 1
	end
	return n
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
	training.RegisterDebugCommand("GrantAmbrosia", function(name: any, n: any)
		local player = target(name)
		return if player then debugAmbrosia(player, n) else "no player"
	end)
	training.RegisterDebugCommand("GrantCosmetic", function(name: any, id: any)
		local player = target(name)
		return if player then debugCosmetic(player, id) else "no player"
	end)
	-- runs the real receipt path with a fake purchase id (same id twice: granted once)
	training.RegisterDebugCommand("SimulateReceipt", function(name: any, bundleId: any, purchaseId: any)
		local player = target(name)
		local bundle = Cosmetics.Bundle(bundleId or "ambrosia_1")
		if not player or not bundle then
			return "no player or bundle"
		end
		local decision = grantReceipt(player, bundle, tostring(purchaseId or "test"))
		return `{decision.Name} -> {CosmeticService.Ambrosia(player)}`
	end)
	training.RegisterDebugCommand("EquipCosmetic", function(name: any, slot: any, id: any)
		local player = target(name)
		if player then
			equipCosmetic(player, slot, id)
		end
		return player and player:GetAttribute("Cos_" .. tostring(slot))
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function CosmeticService.Start()
	if started then
		return
	end
	started = true

	MarketplaceService.ProcessReceipt = processReceipt

	local profiles = getProfileService()
	if profiles then
		local function ready(player: Player)
			task.defer(function()
				grantEarned(player)
				CosmeticService.Publish(player)
			end)
		end
		profiles.Loaded:Connect(ready)
		profiles.ActiveChanged:Connect(ready)
	end
	local achievements = getAchievementService()
	if achievements and achievements.Unlocked then
		achievements.Unlocked:Connect(function(player: Player, achievementId: string)
			for _, def in Cosmetics.List() do
				if def.Unlock and def.Unlock.Kind == "Achievement" and def.Unlock.Achievement == achievementId then
					CosmeticService.Grant(player, def.Id, "Achievement")
				end
			end
		end)
	end

	OnlineNet.On("GetState", CosmeticService.Publish)
	OnlineNet.On("GetCosmetics", CosmeticService.Publish)
	OnlineNet.On("BuyCosmetic", buyCosmetic)
	OnlineNet.On("EquipCosmetic", equipCosmetic)
	OnlineNet.On("BuyBundle", buyBundle)
	OnlineNet.On("ShopFunnel", function(player, step)
		if step == 1 or step == 2 then
			shopFunnel(player, step)
		end
	end)
	OnlineNet.On("DebugGrantAmbrosia", function(player, n)
		if OnlineNet.IsStudio then
			debugAmbrosia(player, n)
		end
	end)
	OnlineNet.On("DebugGrantCosmetic", function(player, id)
		if OnlineNet.IsStudio then
			debugCosmetic(player, id)
		end
	end)
	if OnlineNet.IsStudio then
		task.defer(registerDebugCommands)
	end

	Players.PlayerRemoving:Connect(function(player)
		lastAction[player] = nil
		pendingReceipt[player] = nil
	end)
	-- profiles already loaded before this service started
	for _, player in Players:GetPlayers() do
		if profiles and profiles.IsLoaded(player) then
			task.spawn(function()
				grantEarned(player)
				CosmeticService.Publish(player)
			end)
		end
	end
end

return CosmeticService
