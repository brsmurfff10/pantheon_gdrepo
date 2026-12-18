-- Pantheon Online: the Agora Exchange, the player market (roblox/ONLINE.md "The Agora Exchange"). Rules live in
-- Shared/Online/Exchange, storage in ExchangeStore (DataStore records + MemoryStore browse index live, plain tables in
-- Studio), the window in Controllers/Online/ExchangeUi.
--
-- Access: an Agora Broker (Npcs "AgoraBroker", within Exchange.BrokerRange) or anywhere inside a town's safe zone,
-- in the world (not in a dungeon, raid, Trial or home), out of combat. Every action re-checks it.
--
-- Escrow and claims (dupe-proof; nothing lost on a crash). The listing record `l_<id>` (ExchangeStore) is the escrow
-- and the only place a listing's state changes: Active -> Sold | Cancelled | Expired (| Void: it never went live).
-- Every transition is an UpdateAsync that re-checks the state. The hero's own claims live in Profile.Exchange.Open
-- = { [id] = Claim } (written only by the server holding the session lock), so a claim is applied once: collecting
-- removes the claim and adds the gold / item in the same profile mutation.
--   Claim = { R = "S" (seller) | "B" (buyer), T = created, P = true while pending, Item? / Stack? (seller escrow backup
--             while the record is being written), Dep (deposit), Paid + Key (buyer: the gold paid, the idempotency
--             key written into the record) }
--   List:    check -> take the item / stack + the deposit, add a pending seller claim with the escrow backup ->
--            SaveNow (live) -> write the record (create-only) -> index it -> clear the pending flag and the backup.
--            A crash in between: on the next load the pending claim is reconciled: no record -> a Void record is
--            written (so the listing can never appear later) and the backup comes back through the mailbox.
--   Buy:     check (fresh read: Active, not expired, the price the buyer saw) -> take the gold, add a pending buyer
--            claim with a fresh Key -> SaveNow (live) -> UpdateAsync Active -> Sold { Buyer, BuyKey = Key } -> unindex,
--            history, notify the seller (MessagingService). Lost race: the gold comes back. A crash in between: on the
--            next load the record says whether BuyKey is ours (claimable) or not (refund).
--   Cancel:  UpdateAsync Active -> Cancelled (the deposit is kept: a gold sink); the item waits in the mailbox.
--   Expire:  lazy: an Active record past Expires is shown expired and becomes Expired when its seller collects.
--   Collect: seller: Sold -> price - 5% tax + deposit in gold; Cancelled / Expired / Void -> the escrow back (Void also
--            refunds the deposit). Buyer: the item / stack (fresh Guid). Then (after the profile save landed) the record
--            is flagged SellerDone / BuyerDone and removed once both are.
-- Live, the profile must be saveable (CanSave) and SaveNow must land before any record is written; Studio's memory
-- backend skips the saves.
--
-- OnlineAction: ExchangeOpen, ExchangeState, ExchangeSearch(query), ExchangeHistory(historyKey),
--   ExchangeQuote(spec), ExchangeSell(spec, price, hours), ExchangeBuy(listingId, price), ExchangeCancel(listingId),
--   ExchangeCollect(listingId | "all").  spec = { Kind = "Item", BagIndex } | { Kind = "Material" | "Consumable", Id, N }
-- OnlineEvent: "Exchange" { Open?, Gold, Mine = { row }, Mail = { row }, MailCount, Active, Max, Backend },
--   "ExchangeResults" { Query, Page, Pages, Total, Rows, Capped }, "ExchangeHistory" { Key, Sales, Avg, Suggest? },
--   "ExchangeMail" { Count }, "ExchangeDone" { Action, Ok, Id? }, "Toast".
-- Debug (TrainingService.RegisterDebugCommand): MarketSeed(count?, playerName?), MarketList(), MarketExpire(playerName? |
--   "all"), MarketClear(), MarketBotBuy(playerName?), MarketGold(n?, playerName?), MarketState(playerName?), MarketLog().

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Exchange = require(ReplicatedStorage.Shared.Online.Exchange)
local Professions = require(ReplicatedStorage.Shared.Online.Professions)
local Classes = require(ReplicatedStorage.Shared.Online.Classes)
local OnlineNet = require(script.Parent.OnlineNet)
local Store = require(script.Parent.ExchangeStore)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getInventory = OnlineNet.Lazy("Online/InventoryService")
local getProfessions = OnlineNet.Lazy("Online/ProfessionService")
local getItemService = OnlineNet.Lazy("Online/ItemService")
local getNpcService = OnlineNet.Lazy("Online/NpcService")
local getWorldService = OnlineNet.Lazy("Online/WorldService")
local getPartyService = OnlineNet.Lazy("Online/PartyService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getTraining = OnlineNet.Lazy("TrainingService")

local ExchangeService = {}

local settings = (Config :: any).Online or {}
local MAX_GOLD = settings.MaxGold or 1e12
local LIVE = Store.Kind == "Live"
local BROWSE_TTL = if LIVE then 15 else 1 -- seconds a category's index is cached per server
local HISTORY_TTL = if LIVE then 60 else 0
local MAX_PER_CATEGORY = 1000 -- browse reads at most the cheapest 1,000 of a category
local MAX_CLAIMS = 60 -- open claims per account (listings + unclaimed mail)
local COOLDOWNS = { Open = 0.5, State = 0.5, Search = 0.35, History = 0.15, Sell = 1, Buy = 0.75, Cancel = 0.5, Collect = 0.2, Quote = 0.3, HistoryRead = 1 }
local RECONCILE_EVERY = 60

local started = false
local busy: { [Player]: boolean } = {}
local lastAction: { [Player]: { [string]: number } } = {}
local records: { [Player]: { [string]: any } } = {} -- per player: listing id -> the last record read (false: none)
local browseCache: { [string]: { At: number, Rows: { any } } } = {}
local historyCache: { [string]: { At: number, Sales: { any } } } = {}
local journal: { string } = {}
local cleaned: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any -- Profile.Exchange tables validated this session

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function call(module: any, fn: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[fn]) ~= "function" then
		return false, nil
	end
	return pcall(module[fn], ...)
end

local function log(text: string)
	local line = `[Exchange] {os.date("!%H:%M:%S")} {text}`
	table.insert(journal, line)
	if #journal > 200 then
		table.remove(journal, 1)
	end
	if OnlineNet.IsStudio then
		print(line)
	end
end

local function heroName(player: Player): string
	local name = player:GetAttribute("OnlineHero")
	return if typeof(name) == "string" and name ~= "" then name else player.DisplayName
end

local function deepCopy(v: any): any
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, value in v do
		out[k] = deepCopy(value)
	end
	return out
end

local function newId(): string
	return (string.gsub(HttpService:GenerateGUID(false), "-", ""))
end

local function profileOf(player: Player): any
	local ps = getProfileService()
	if not (ps and ps.IsLoaded(player)) then
		return nil
	end
	return ps.Get(player)
end

local function classOf(player: Player): string?
	local ps = getProfileService()
	local hero = ps and ps.Active(player)
	local ok, classId = pcall(Classes.Of, hero)
	return if ok and typeof(classId) == "string" then classId else nil
end

local function cool(player: Player, kind: string): boolean
	local list = lastAction[player]
	if not list then
		list = {}
		lastAction[player] = list
	end
	local now = os.clock()
	if list[kind] and now - list[kind] < (COOLDOWNS[kind] or 0.5) then
		return false
	end
	list[kind] = now
	return true
end

local function markDirty(player: Player)
	local ps = getProfileService()
	if ps then
		ps.MarkDirty(player)
	end
end

-- Live: the profile must land in the DataStore before the shared record changes. Memory: nothing to save.
local function saveNow(player: Player): boolean
	if not LIVE then
		return true
	end
	local ps = getProfileService()
	return ps ~= nil and ps.CanSave(player) and ps.SaveNow(player) == true
end

local function saveSoon(player: Player)
	local ps = getProfileService()
	if ps then
		if LIVE then
			ps.SaveSoon(player)
		else
			ps.MarkDirty(player)
		end
	end
end

local function recordKey(id: string): string
	return "l_" .. id
end

----------------------------------------------------------------------------------------------------
-- Claims (Profile.Exchange)
----------------------------------------------------------------------------------------------------

local function cleanStack(raw: any): any?
	if type(raw) ~= "table" or (raw.Kind ~= "Material" and raw.Kind ~= "Consumable") then
		return nil
	end
	if not Exchange.StackDef(raw.Kind, raw.Id) or not OnlineNet.IsInt(raw.N, 1, Exchange.MaxStack) then
		return nil
	end
	return { Kind = raw.Kind, Id = raw.Id, N = raw.N }
end

local function sanitizeClaims(profile: any)
	local data = if type(profile.Exchange) == "table" then profile.Exchange else {}
	local open = {}
	local ps = getProfileService()
	if type(data.Open) == "table" then
		for id, raw in data.Open do
			if typeof(id) == "string" and #id <= 64 and type(raw) == "table" and (raw.R == "S" or raw.R == "B") then
				local claim: any = { R = raw.R, T = if OnlineNet.IsNumber(raw.T, 0) then math.floor(raw.T) else os.time() }
				if raw.P == true then
					claim.P = true
				end
				if raw.Item ~= nil and ps then
					claim.Item = ps.SanitizeItem(raw.Item)
				end
				claim.Stack = cleanStack(raw.Stack)
				if OnlineNet.IsInt(raw.Dep, 0, 1e9) then
					claim.Dep = raw.Dep
				end
				if OnlineNet.IsInt(raw.Paid, 0, 1e9) then
					claim.Paid = raw.Paid
				end
				if typeof(raw.Key) == "string" and #raw.Key <= 64 then
					claim.Key = raw.Key
				end
				open[id] = claim
			end
		end
	end
	profile.Exchange = {
		Open = open,
		Sold = if OnlineNet.IsInt(data.Sold, 0) then data.Sold else 0,
		Bought = if OnlineNet.IsInt(data.Bought, 0) then data.Bought else 0,
	}
	cleaned[profile.Exchange] = true
end

local function claimsOf(player: Player): { [string]: any }?
	local profile = profileOf(player)
	if not profile then
		return nil
	end
	if type(profile.Exchange) ~= "table" or not cleaned[profile.Exchange] then
		sanitizeClaims(profile)
	end
	return profile.Exchange.Open
end

local function claimCount(claims: { [string]: any }): number
	local n = 0
	for _ in claims do
		n += 1
	end
	return n
end

----------------------------------------------------------------------------------------------------
-- Records and summaries
----------------------------------------------------------------------------------------------------

local function summarize(rec: any): any
	return {
		Id = rec.Id,
		Seller = rec.Seller,
		SellerName = rec.SellerName,
		Kind = rec.Kind,
		Item = rec.Item,
		StackId = rec.StackId,
		Count = rec.Count,
		Price = rec.Price,
		Created = rec.Created,
		Expires = rec.Expires,
		Level = rec.Level,
	}
end

local function cacheRecord(player: Player, id: string, rec: any)
	local list = records[player]
	if not list then
		list = {}
		records[player] = list
	end
	list[id] = if rec ~= nil then rec else false
end

-- The state a claim's record is in, as the hero sees it now.
local function stateOf(claim: any, rec: any): string
	if claim.P then
		return "Pending"
	end
	if not rec then
		-- no record but the escrow backup: the listing never went live (a failed write)
		return if claim.R == "S" and (claim.Item or claim.Stack) then "Void" else "Unknown"
	end
	if rec.State == "Active" and (tonumber(rec.Expires) or 0) <= os.time() then
		return "Expired"
	end
	return rec.State
end

local function claimable(claim: any, rec: any): boolean
	local state = stateOf(claim, rec)
	if claim.R == "S" then
		return state == "Sold" or state == "Cancelled" or state == "Expired" or state == "Void"
	end
	return state == "Sold" and rec and rec.BuyKey == claim.Key or false
end

local function invalidate(category: string?)
	if category then
		browseCache[category] = nil
	else
		table.clear(browseCache)
	end
end

----------------------------------------------------------------------------------------------------
-- Access
----------------------------------------------------------------------------------------------------

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

-- nil when the player may use the Exchange now, else why not.
local function accessBlocker(player: Player): string?
	if player:GetAttribute("InWorld") ~= true then
		return "Enter the world first."
	end
	if player:GetAttribute("InOnlineRun") or player:GetAttribute("InTrial") or player:GetAttribute("InHouse") then
		return "The Agora doesn't reach into dungeons, raids or homes."
	end
	local ok, fighting = call(getPartyService(), "InCombat", player)
	if (ok and fighting == true) or player:GetAttribute("Fighting") == true then
		return "You can't trade on the Exchange while in combat."
	end
	if not profileOf(player) then
		return "Your profile is still loading."
	end
	local okNear, near = call(getNpcService(), "InRange", player, "AgoraBroker", Exchange.BrokerRange)
	if okNear and near == true then
		return nil
	end
	local root = rootOf(player)
	local okSafe, safe = false, false
	if root then
		okSafe, safe = call(getWorldService(), "InSafeZone", root.Position, player:GetAttribute("OnlineZone"))
	end
	if okSafe and safe == true then
		return nil
	end
	return "Visit an Agora Broker, or open the Exchange from inside any town."
end

local function liveGuard(player: Player): string?
	if not LIVE then
		return nil
	end
	local ps = getProfileService()
	if not (ps and ps.CanSave(player)) then
		return "The Exchange is unavailable: your profile can't be saved this session."
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Publishing
----------------------------------------------------------------------------------------------------

local function rowFor(player: Player, id: string, claim: any): any
	local rec = (records[player] or {})[id] or nil
	local state = stateOf(claim, rec)
	local row: any = {
		Id = id,
		Role = claim.R,
		State = state,
		Claimable = claimable(claim, rec),
		Created = claim.T,
	}
	if rec then
		row.Kind = rec.Kind
		row.Item = rec.Item
		row.StackId = rec.StackId
		row.Count = rec.Count
		row.Price = rec.Price
		row.Expires = rec.Expires
		row.Hours = rec.Hours
		row.Deposit = rec.Deposit
		row.SellerName = rec.SellerName
		row.BuyerName = rec.BuyerName
		row.SoldAt = rec.SoldAt
	end
	if not row.Kind then
		-- a pending or void listing: the escrow backup in the claim
		if claim.Item then
			row.Kind, row.Item = "Item", claim.Item
		elseif claim.Stack then
			row.Kind, row.StackId, row.Count = claim.Stack.Kind, claim.Stack.Id, claim.Stack.N
		end
		row.Deposit = claim.Dep
		row.Price = claim.Paid
	end
	if claim.R == "S" and state == "Sold" and rec then
		row.Tax = Exchange.Tax(rec.Price)
		row.Gold = Exchange.Proceeds(rec.Price, rec.Deposit or 0)
	elseif claim.R == "S" and state == "Void" then
		row.Gold = claim.Dep or (rec and rec.Deposit) or 0
	end
	return row
end

local function mailCount(player: Player): number
	local claims = claimsOf(player)
	local n = 0
	for id, claim in claims or {} do
		if claimable(claim, (records[player] or {})[id] or nil) then
			n += 1
		end
	end
	return n
end

local function activeCount(player: Player): number
	local claims = claimsOf(player)
	local n = 0
	for id, claim in claims or {} do
		if claim.R == "S" then
			local state = stateOf(claim, (records[player] or {})[id] or nil)
			if state == "Active" or state == "Pending" or state == "Unknown" then
				n += 1
			end
		end
	end
	return n
end

local function publish(player: Player, open: boolean?)
	local claims = claimsOf(player)
	if not claims then
		return
	end
	local profile = profileOf(player)
	local mine, mail = {}, {}
	for id, claim in claims do
		local row = rowFor(player, id, claim)
		if row.Claimable then
			table.insert(mail, row)
		elseif claim.R == "S" then
			table.insert(mine, row)
		end
	end
	table.sort(mine, function(a, b)
		return (a.Created or 0) > (b.Created or 0)
	end)
	table.sort(mail, function(a, b)
		return (a.SoldAt or a.Created or 0) > (b.SoldAt or b.Created or 0)
	end)
	OnlineNet.Fire(player, "Exchange", {
		Open = open,
		Gold = profile and profile.Gold or 0,
		Mine = mine,
		Mail = mail,
		MailCount = #mail,
		Active = activeCount(player),
		Max = Exchange.MaxListings,
		Backend = Store.Kind,
	})
	OnlineNet.Fire(player, "ExchangeMail", { Count = #mail })
end

local function publishMail(player: Player)
	OnlineNet.Fire(player, "ExchangeMail", { Count = mailCount(player) })
end

local function done(player: Player, action: string, ok: boolean, id: string?)
	OnlineNet.Fire(player, "ExchangeDone", { Action = action, Ok = ok, Id = id })
end

----------------------------------------------------------------------------------------------------
-- Reconciliation (pending claims after a crash / failed write) and refresh
----------------------------------------------------------------------------------------------------

local function reconcileCreate(player: Player, id: string, claim: any): boolean
	local uid = player.UserId
	local ok, written, old = Store.Update(recordKey(id), function(current)
		if current == nil then
			return { Id = id, State = "Void", Seller = uid, Created = os.time() }
		end
		return nil
	end)
	if not ok then
		return false
	end
	claim.P = nil
	if old == nil and written then
		cacheRecord(player, id, written)
		log(`{player.Name}: pending listing {id} never landed; voided, escrow returns through the mailbox`)
	else
		cacheRecord(player, id, old)
		claim.Item, claim.Stack = nil, nil -- the record holds the escrow
		if old and old.State == "Active" and (old.Expires or 0) > os.time() then
			Store.IndexSet(Exchange.CategoryOf(old), id, summarize(old), old.Price, old.Expires - os.time())
		end
	end
	markDirty(player)
	return true
end

local function reconcileBuy(player: Player, id: string, claim: any): boolean
	local ok, rec = Store.Read(recordKey(id))
	if not ok then
		return false
	end
	local claims = claimsOf(player)
	if not claims or claims[id] ~= claim then
		return true
	end
	if rec and rec.State == "Sold" and rec.BuyKey == claim.Key then
		claim.P = nil
		cacheRecord(player, id, rec)
		log(`{player.Name}: pending purchase {id} confirmed`)
	else
		claims[id] = nil
		local inv = getInventory()
		if claim.Paid and claim.Paid > 0 and inv then
			inv.AddGold(player, claim.Paid)
		end
		log(`{player.Name}: pending purchase {id} did not land; refunded {claim.Paid or 0}`)
	end
	saveSoon(player)
	return true
end

local function reconcile(player: Player)
	local claims = claimsOf(player)
	for id, claim in claims or {} do
		if claim.P then
			if claim.R == "S" then
				reconcileCreate(player, id, claim)
			else
				reconcileBuy(player, id, claim)
			end
		end
	end
end

-- Re-reads every claim's record (on load, on open).
local function refresh(player: Player)
	local claims = claimsOf(player)
	for id, claim in claims or {} do
		if player.Parent ~= Players then
			return
		end
		if not claim.P then
			local ok, rec = Store.Get(recordKey(id))
			if ok then
				cacheRecord(player, id, rec)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Selling
----------------------------------------------------------------------------------------------------

local function regift(item: any): any
	local copy = deepCopy(item)
	copy.Guid = HttpService:GenerateGUID(false)
	return copy
end

-- Takes what `spec` names out of the hero's bag / materials. Returns (escrow item?, stack?, reason?).
local function takeEscrow(player: Player, spec: any): (any?, any?, string?)
	if type(spec) ~= "table" then
		return nil, nil, "Nothing to sell."
	end
	if spec.Kind == "Item" then
		local inv = getInventory()
		if not inv or not OnlineNet.IsInt(spec.BagIndex, 1, settings.BagSize or 40) then
			return nil, nil, "Pick an item from your bag."
		end
		local item = inv.GetBag(player)[spec.BagIndex]
		if type(item) ~= "table" then
			return nil, nil, "That bag slot is empty."
		end
		local bound, why = Exchange.IsBound(item)
		if bound then
			return nil, nil, `{why or "Soulbound"}: it can't be sold on the Exchange.`
		end
		local taken = inv.TakeItem(player, spec.BagIndex, "Exchange")
		if not taken then
			return nil, nil, "That item is no longer in your bag."
		end
		return taken, nil, nil
	end
	local stack = cleanStack(spec)
	if not stack then
		return nil, nil, "Pick something to sell."
	end
	local prof = getProfessions()
	if not prof then
		return nil, nil, "Professions are unavailable."
	end
	local ok = if stack.Kind == "Material"
		then prof.Take(player, { [stack.Id] = stack.N })
		else prof.TakeConsumable(player, stack.Id, stack.N)
	if not ok then
		return nil, nil, "You don't have that many."
	end
	return nil, stack, nil
end

-- Puts an escrow back into the hero's bag / materials (a failed listing). True when it fit.
local function returnEscrow(player: Player, item: any?, stack: any?): boolean
	if item then
		local inv = getInventory()
		return inv ~= nil and inv.Give(player, regift(item))
	elseif stack then
		local prof = getProfessions()
		if not prof then
			return false
		end
		return if stack.Kind == "Material" then prof.Give(player, stack.Id, stack.N) else prof.GiveConsumable(player, stack.Id, stack.N)
	end
	return true
end

local function stackRoom(player: Player, stack: any): boolean
	local prof = getProfessions()
	if not prof then
		return false
	end
	local have = if stack.Kind == "Material" then prof.Count(player, stack.Id) else prof.ConsumableCount(player, stack.Id)
	return have + stack.N <= (Professions.StackCap or 9999)
end

local function sell(player: Player, spec: any, price: any, hours: any)
	if not Exchange.ValidPrice(price) then
		OnlineNet.Toast(player, `Prices run from {Exchange.MinPrice} to {Exchange.MaxPrice} gold.`, "Warn")
		return done(player, "Sell", false)
	end
	if not Exchange.ValidDuration(hours) then
		return done(player, "Sell", false)
	end
	local claims = claimsOf(player)
	local profile = profileOf(player)
	local inv = getInventory()
	if not (claims and profile and inv) then
		return done(player, "Sell", false)
	end
	if activeCount(player) >= Exchange.MaxListings then
		OnlineNet.Toast(player, `You already have {Exchange.MaxListings} listings on the Exchange.`, "Warn")
		return done(player, "Sell", false)
	end
	if claimCount(claims) >= MAX_CLAIMS then
		OnlineNet.Toast(player, "Collect your Agora mailbox first.", "Warn")
		return done(player, "Sell", false)
	end
	local deposit = Exchange.Deposit(price, hours)
	if (profile.Gold or 0) < deposit then
		OnlineNet.Toast(player, `The listing deposit is {deposit} gold.`, "Warn")
		return done(player, "Sell", false)
	end

	-- 1. escrow (no yields from here to the claim)
	local item, stack, why = takeEscrow(player, spec)
	if not (item or stack) then
		OnlineNet.Toast(player, why or "Can't list that.", "Warn")
		return done(player, "Sell", false)
	end
	if not inv.SpendGold(player, deposit) then
		returnEscrow(player, item, stack)
		return done(player, "Sell", false)
	end
	local id = newId()
	local claim: any = { R = "S", T = os.time(), P = true, Item = item and deepCopy(item), Stack = stack, Dep = deposit }
	claims[id] = claim
	markDirty(player)

	local function undo(reason: string)
		claims[id] = nil
		inv.AddGold(player, deposit)
		if not returnEscrow(player, item, stack) then
			-- the bag filled up meanwhile: keep it as a void listing so the mailbox returns it
			claims[id] = { R = "S", T = os.time(), Item = item and deepCopy(item), Stack = stack, Dep = 0 }
			cacheRecord(player, id, { Id = id, State = "Void", Seller = player.UserId })
		end
		saveSoon(player)
		OnlineNet.Toast(player, reason, "Warn")
		publish(player)
		done(player, "Sell", false)
	end

	-- 2. the claim lands in the profile before the record exists
	if not saveNow(player) then
		return undo("The Exchange couldn't save your listing. Nothing was listed.")
	end

	-- 3. the record (create-only)
	local now = os.time()
	local level = if item then item.ItemLevel else ((Exchange.StackDef(stack.Kind, stack.Id) or {}).Tier or 1)
	local rec = {
		Id = id,
		Seller = player.UserId,
		SellerName = heroName(player),
		Kind = if item then "Item" else stack.Kind,
		Item = item,
		StackId = stack and stack.Id,
		Count = stack and stack.N,
		Price = price,
		Deposit = deposit,
		Hours = hours,
		Created = now,
		Expires = now + hours * 3600,
		Level = level,
		State = "Active",
	}
	local ok, written = Store.Update(recordKey(id), function(old)
		if old ~= nil then
			return nil
		end
		return rec
	end)
	if not ok then
		-- unknown: leave the claim pending; the reconciler voids or confirms it
		OnlineNet.Toast(player, "The Exchange is busy. Your item is safe: it will be listed or returned shortly.", "Warn")
		publish(player)
		return done(player, "Sell", false)
	end
	if not written then
		return undo("That listing id was taken. Please try again.")
	end

	-- 4. the browse index
	local category = Exchange.CategoryOf(rec)
	if not Store.IndexSet(category, id, summarize(rec), rec.Price, hours * 3600) then
		Store.Update(recordKey(id), function(old)
			if old and old.State == "Active" and old.BuyKey == nil then
				old.State = "Void"
				return old
			end
			return nil
		end)
		claim.P = nil
		cacheRecord(player, id, { Id = id, State = "Void", Seller = player.UserId })
		saveSoon(player)
		OnlineNet.Toast(player, "The market index is full right now; your item is waiting in your Agora mailbox.", "Warn")
		publish(player)
		return done(player, "Sell", false)
	end

	-- 5. live
	claim.P = nil
	claim.Item, claim.Stack = nil, nil
	cacheRecord(player, id, rec)
	invalidate(category)
	saveSoon(player)
	log(`{player.Name} listed {Exchange.NameOf(rec)}{if stack then ` x{stack.N}` else ""} for {price} ({hours}h, deposit {deposit}) [{id}]`)
	OnlineNet.Toast(player, `Listed {Exchange.NameOf(rec)} for {price} gold.`, "Loot")
	publish(player)
	done(player, "Sell", true, id)
end

----------------------------------------------------------------------------------------------------
-- Buying
----------------------------------------------------------------------------------------------------

local function appendHistory(rec: any)
	local key = "h_" .. Exchange.HistoryKey(rec)
	local unit = Exchange.UnitPrice(rec)
	local ok, written = Store.Update(key, function(old)
		local sales = if type(old) == "table" and type(old.S) == "table" then old.S else {}
		table.insert(sales, { P = math.floor(unit * 100 + 0.5) / 100, N = rec.Count or 1, T = os.time() })
		while #sales > Exchange.HistorySize do
			table.remove(sales, 1)
		end
		return { S = sales }
	end)
	if ok and written then
		historyCache[Exchange.HistoryKey(rec)] = { At = os.clock(), Sales = written.S }
	end
end

local function buy(player: Player, id: any, seenPrice: any)
	if not OnlineNet.IsString(id, 64) or not OnlineNet.IsInt(seenPrice, Exchange.MinPrice, Exchange.MaxPrice) then
		return done(player, "Buy", false)
	end
	local claims = claimsOf(player)
	local profile = profileOf(player)
	local inv = getInventory()
	if not (claims and profile and inv) then
		return done(player, "Buy", false)
	end
	if claims[id] then
		OnlineNet.Toast(player, if claims[id].R == "B" then "You already bought that: it's in your Agora mailbox." else "That's your own listing.", "Warn")
		return done(player, "Buy", false)
	end
	if claimCount(claims) >= MAX_CLAIMS then
		OnlineNet.Toast(player, "Collect your Agora mailbox first.", "Warn")
		return done(player, "Buy", false)
	end
	local ok, rec = Store.Read(recordKey(id))
	if not ok then
		OnlineNet.Toast(player, "The Exchange is busy. Try again in a moment.", "Warn")
		return done(player, "Buy", false)
	end
	local now = os.time()
	if not rec or rec.State ~= "Active" or (rec.Expires or 0) <= now then
		OnlineNet.Toast(player, "That listing is gone.", "Warn")
		if rec then
			Store.IndexRemove(Exchange.CategoryOf(rec), id)
		end
		invalidate()
		return done(player, "Buy", false, id)
	end
	if rec.Seller == player.UserId then
		OnlineNet.Toast(player, "That's your own listing.", "Warn")
		return done(player, "Buy", false)
	end
	if rec.Price ~= seenPrice then
		OnlineNet.Toast(player, "That listing's price changed. Check it again.", "Warn")
		return done(player, "Buy", false)
	end
	if (profile.Gold or 0) < rec.Price then
		OnlineNet.Toast(player, "You don't have enough gold.", "Warn")
		return done(player, "Buy", false)
	end

	-- 1. pay into a pending claim (no yields until the save)
	if not inv.SpendGold(player, rec.Price) then
		return done(player, "Buy", false)
	end
	local key = newId()
	local claim: any = { R = "B", T = now, P = true, Paid = rec.Price, Key = key }
	claims[id] = claim
	markDirty(player)
	if not saveNow(player) then
		claims[id] = nil
		inv.AddGold(player, rec.Price)
		saveSoon(player)
		OnlineNet.Toast(player, "The Exchange couldn't save your purchase. You were not charged.", "Warn")
		return done(player, "Buy", false)
	end

	-- 2. Active -> Sold (atomic; the key makes a retried write recognisable)
	local buyerName = heroName(player)
	local okSold, written, old = Store.Update(recordKey(id), function(current)
		if type(current) ~= "table" then
			return nil
		end
		if current.BuyKey == key then
			return nil -- already ours (a retried write)
		end
		if current.State ~= "Active" or (current.Expires or 0) <= os.time() or current.Price ~= seenPrice then
			return nil
		end
		current.State = "Sold"
		current.Buyer = player.UserId
		current.BuyerName = buyerName
		current.BuyKey = key
		current.SoldAt = os.time()
		return current
	end)
	if not okSold then
		OnlineNet.Toast(player, "The Exchange is busy. Your gold is safe: the purchase completes or is refunded shortly.", "Warn")
		publish(player)
		return done(player, "Buy", false)
	end
	local sold = written or (type(old) == "table" and old.BuyKey == key and old) or nil
	if not sold then
		claims[id] = nil
		inv.AddGold(player, rec.Price)
		saveSoon(player)
		Store.IndexRemove(Exchange.CategoryOf(rec), id)
		invalidate()
		OnlineNet.Toast(player, "Someone else bought it first. Your gold was returned.", "Warn")
		return done(player, "Buy", false, id)
	end

	-- 3. done: unindex, history, tell the seller
	claim.P = nil
	cacheRecord(player, id, sold)
	profile.Exchange.Bought = (profile.Exchange.Bought or 0) + 1
	saveSoon(player)
	Store.IndexRemove(Exchange.CategoryOf(sold), id)
	invalidate(Exchange.CategoryOf(sold))
	appendHistory(sold)
	Store.Publish({ K = "Sold", U = sold.Seller, L = id, P = sold.Price, N = Exchange.NameOf(sold) })
	call(getAchievements(), "Progress", player, "ExchangeBought", 1)
	log(`{player.Name} bought {Exchange.NameOf(sold)} for {sold.Price} from {sold.SellerName} ({sold.Seller}) [{id}]`)
	OnlineNet.Toast(player, `Bought {Exchange.NameOf(sold)} for {sold.Price} gold. Collect it from your Agora mailbox.`, "Loot")
	publish(player)
	done(player, "Buy", true, id)
end

----------------------------------------------------------------------------------------------------
-- Cancel and collect
----------------------------------------------------------------------------------------------------

local function cancel(player: Player, id: any)
	local claims = claimsOf(player)
	local claim = claims and OnlineNet.IsString(id, 64) and claims[id]
	if not claim or claim.R ~= "S" or claim.P then
		return done(player, "Cancel", false)
	end
	local uid = player.UserId
	local ok, written, old = Store.Update(recordKey(id), function(current)
		if type(current) == "table" and current.State == "Active" and current.Seller == uid then
			current.State = "Cancelled"
			current.EndedAt = os.time()
			return current
		end
		return nil
	end)
	if not ok then
		OnlineNet.Toast(player, "The Exchange is busy. Try again in a moment.", "Warn")
		return done(player, "Cancel", false)
	end
	if not written then
		cacheRecord(player, id, old)
		OnlineNet.Toast(player, if old and old.State == "Sold" then "Too late: it has already sold!" else "That listing can't be cancelled.", "Warn")
		publish(player)
		return done(player, "Cancel", false)
	end
	cacheRecord(player, id, written)
	Store.IndexRemove(Exchange.CategoryOf(written), id)
	invalidate(Exchange.CategoryOf(written))
	log(`{player.Name} cancelled {Exchange.NameOf(written)} [{id}] (deposit {written.Deposit} kept)`)
	OnlineNet.Toast(player, "Listing cancelled. Your item is in your Agora mailbox (the deposit is kept).", "Info")
	publish(player)
	done(player, "Cancel", true, id)
end

-- Flags the record after the hero's side is safely saved; removes it once both sides are done.
local function flagDone(id: string, field: string)
	task.spawn(function()
		local ok, written = Store.Update(recordKey(id), function(current)
			if type(current) ~= "table" then
				return nil
			end
			current[field] = true
			return current
		end)
		if ok and written and (written.State ~= "Sold" or (written.SellerDone and written.BuyerDone)) then
			Store.Remove(recordKey(id))
		end
	end)
end

-- One claim. Returns (ok, reason?).
local function collectOne(player: Player, id: string): (boolean, string?)
	local claims = claimsOf(player)
	local claim = claims and claims[id]
	local profile = profileOf(player)
	local inv = getInventory()
	if not (claim and profile and inv) or claim.P then
		return false, nil
	end
	local ok, rec = Store.Read(recordKey(id))
	if not ok then
		return false, "The Exchange is busy. Try again in a moment."
	end
	-- an expired listing becomes Expired now (atomically: it can't sell at the same moment)
	if claim.R == "S" and rec and rec.State == "Active" and (rec.Expires or 0) <= os.time() then
		local okExp, written, old = Store.Update(recordKey(id), function(current)
			if type(current) == "table" and current.State == "Active" and (current.Expires or 0) <= os.time() then
				current.State = "Expired"
				current.EndedAt = os.time()
				return current
			end
			return nil
		end)
		if not okExp then
			return false, "The Exchange is busy. Try again in a moment."
		end
		rec = written or old
		if written then
			Store.IndexRemove(Exchange.CategoryOf(written), id)
		end
	end
	cacheRecord(player, id, rec)
	if not claimable(claim, rec) then
		return false, nil
	end
	local state = stateOf(claim, rec)
	local text: string
	if claim.R == "S" and state == "Sold" then
		local gold = Exchange.Proceeds(rec.Price, rec.Deposit or 0)
		if (profile.Gold or 0) + gold > MAX_GOLD then
			return false, "You can't carry that much gold."
		end
		claims[id] = nil
		inv.AddGold(player, gold)
		profile.Exchange.Sold = (profile.Exchange.Sold or 0) + 1
		text = `+{gold} gold: {Exchange.NameOf(rec)} sold (tax {Exchange.Tax(rec.Price)})`
		log(`{player.Name} collected {gold} for {Exchange.NameOf(rec)} [{id}]`)
		call(getAchievements(), "Progress", player, "ExchangeSold", 1)
	elseif claim.R == "S" then
		-- the escrow comes home (the record's copy, or the claim's backup for a void listing)
		local item = if rec and rec.Kind == "Item" then rec.Item else claim.Item
		local stack = if rec and (rec.Kind == "Material" or rec.Kind == "Consumable")
			then { Kind = rec.Kind, Id = rec.StackId, N = rec.Count }
			else claim.Stack
		if item and inv.FreeBagSlots(player) < 1 then
			return false, "Your bag is full."
		end
		if stack and not stackRoom(player, stack) then
			return false, "You can't carry that many."
		end
		local refund = if state == "Void" then (claim.Dep or (rec and rec.Deposit) or 0) else 0
		claims[id] = nil
		if not returnEscrow(player, item, stack) then
			claims[id] = claim
			return false, "Your bag is full."
		end
		if refund > 0 then
			inv.AddGold(player, refund)
		end
		local name = if item then Exchange.NameOf({ Kind = "Item", Item = item }) elseif stack then Exchange.NameOf({ Kind = stack.Kind, StackId = stack.Id }) else "?"
		text = `Returned: {name}`
		log(`{player.Name} took back {name} ({state}) [{id}]`)
	else
		local item = if rec.Kind == "Item" then rec.Item else nil
		local stack = if not item then { Kind = rec.Kind, Id = rec.StackId, N = rec.Count } else nil
		if item and inv.FreeBagSlots(player) < 1 then
			return false, "Your bag is full."
		end
		if stack and not stackRoom(player, stack) then
			return false, "You can't carry that many."
		end
		claims[id] = nil
		if not returnEscrow(player, item, stack) then
			claims[id] = claim
			return false, "Your bag is full."
		end
		text = `Received: {Exchange.NameOf(rec)}{if stack then ` x{stack.N}` else ""}`
		log(`{player.Name} received {Exchange.NameOf(rec)} [{id}]`)
	end
	-- the profile carries the change; flag the record once it has landed
	local landed = saveNow(player)
	if not LIVE or landed then
		if rec and rec.Id then
			flagDone(id, if claim.R == "S" then "SellerDone" else "BuyerDone")
		end
	end
	if LIVE and not landed then
		saveSoon(player)
	end
	OnlineNet.Toast(player, text, "Loot")
	return true, nil
end

local function collect(player: Player, which: any)
	local claims = claimsOf(player)
	if not claims then
		return done(player, "Collect", false)
	end
	local ids = {}
	if which == "all" then
		for id, claim in claims do
			if claimable(claim, (records[player] or {})[id] or nil) then
				table.insert(ids, id)
			end
		end
	elseif OnlineNet.IsString(which, 64) then
		table.insert(ids, which)
	end
	local any, lastWhy = false, nil
	for _, id in ids do
		local ok, why = collectOne(player, id)
		any = any or ok
		lastWhy = why or lastWhy
		if why == "Your bag is full." or why == "You can't carry that much gold." then
			break
		end
	end
	if lastWhy then
		OnlineNet.Toast(player, lastWhy, "Warn")
	end
	publish(player)
	done(player, "Collect", any)
end

----------------------------------------------------------------------------------------------------
-- Browsing and history
----------------------------------------------------------------------------------------------------

local function categoryRows(category: string): ({ any }, boolean)
	local cached = browseCache[category]
	if cached and os.clock() - cached.At < BROWSE_TTL then
		return cached.Rows, #cached.Rows >= MAX_PER_CATEGORY
	end
	local ok, rows = Store.IndexAll(category, MAX_PER_CATEGORY)
	if not ok then
		return if cached then cached.Rows else {}, false
	end
	browseCache[category] = { At = os.clock(), Rows = rows }
	return rows, #rows >= MAX_PER_CATEGORY
end

local function search(player: Player, raw: any)
	local query = Exchange.CleanQuery(raw)
	local categories = if query.Category == "All" then Exchange.IndexCategories else { query.Category }
	local classId = classOf(player)
	local now = os.time()
	local matched = {}
	local capped = false
	for _, category in categories do
		local rows, full = categoryRows(category)
		capped = capped or full
		for _, row in rows do
			if type(row) == "table" and (tonumber(row.Expires) or 0) > now and Exchange.Matches(row, query, classId) then
				table.insert(matched, row)
			end
		end
	end
	table.sort(matched, Exchange.SortFn(query.Sort))
	local pages = math.max(math.ceil(#matched / Exchange.PageSize), 1)
	local page = math.min(query.Page, pages)
	local out = {}
	for i = (page - 1) * Exchange.PageSize + 1, math.min(page * Exchange.PageSize, #matched) do
		local row = table.clone(matched[i])
		row.Mine = row.Seller == player.UserId
		row.Seller = nil
		table.insert(out, row)
	end
	OnlineNet.Fire(player, "ExchangeResults", { Query = query, Page = page, Pages = pages, Total = #matched, Rows = out, Capped = capped })
end

local function historyOf(key: string): { any }
	local cached = historyCache[key]
	if cached and os.clock() - cached.At < HISTORY_TTL then
		return cached.Sales
	end
	local ok, value = Store.Get("h_" .. key)
	local sales = if ok and type(value) == "table" and type(value.S) == "table" then value.S else (cached and cached.Sales or {})
	historyCache[key] = { At = os.clock(), Sales = sales }
	return sales
end

local function stats(sales: { any }): (number?, number?)
	if #sales == 0 then
		return nil, nil
	end
	local total, prices = 0, {}
	for _, s in sales do
		total += tonumber(s.P) or 0
		table.insert(prices, tonumber(s.P) or 0)
	end
	table.sort(prices)
	return total / #sales, prices[math.ceil(#prices / 2)]
end

local function sendHistory(player: Player, key: any)
	if not OnlineNet.IsString(key, 96) then
		return
	end
	-- only real history keys ("Base|Rarity" or "Kind:StackId"), so random keys can't each cost a DataStore read
	local base, rarity = string.match(key, "^([%w_]+)|(%a+)$")
	local kind, stackId = string.match(key, "^(%a+):([%w_]+)$")
	if not ((base and table.find(Exchange.Rarities, rarity)) or (kind and Exchange.StackDef(kind, stackId))) then
		return
	end
	local cached = historyCache[key]
	if LIVE and not (cached and os.clock() - cached.At < HISTORY_TTL) and not cool(player, "HistoryRead") then
		return -- one uncached DataStore read per player per second
	end
	local sales = historyOf(key)
	local avg = stats(sales)
	OnlineNet.Fire(player, "ExchangeHistory", { Key = key, Sales = sales, Avg = avg })
end

-- The history of what `spec` would list as, and a suggested price (the median sale; else a multiple of its vendor value).
local function quote(player: Player, spec: any)
	if type(spec) ~= "table" then
		return
	end
	local listing: any
	local fallback: number
	if spec.Kind == "Item" then
		local inv = getInventory()
		local item = inv and OnlineNet.IsInt(spec.BagIndex, 1, settings.BagSize or 40) and inv.GetBag(player)[spec.BagIndex]
		if type(item) ~= "table" then
			return
		end
		listing = { Kind = "Item", Item = item }
		local ok, value = call(getItemService(), "SalvageValue", item)
		fallback = math.max(((ok and tonumber(value)) or 5) * 6, 5)
	else
		local stack = cleanStack(spec)
		if not stack then
			return
		end
		listing = { Kind = stack.Kind, StackId = stack.Id, Count = stack.N }
		local def = Exchange.StackDef(stack.Kind, stack.Id)
		fallback = math.max(math.floor(((def and (def.Price or 4)) or 4) * 1.5 * stack.N), 1)
	end
	local key = Exchange.HistoryKey(listing)
	local sales = historyOf(key)
	local avg, median = stats(sales)
	local suggest = fallback
	if median then
		suggest = math.max(math.floor(median * (listing.Count or 1) + 0.5), 1)
	end
	OnlineNet.Fire(player, "ExchangeHistory", {
		Key = key,
		Sales = sales,
		Avg = avg,
		Suggest = math.clamp(suggest, Exchange.MinPrice, Exchange.MaxPrice),
		BagIndex = spec.BagIndex,
		StackId = spec.Id,
	})
end

----------------------------------------------------------------------------------------------------
-- Action plumbing
----------------------------------------------------------------------------------------------------

-- Runs fn after the rate (and access) checks; `exclusive` actions run one at a time per player.
local function guarded(kind: string, needsAccess: boolean, fn: (Player, ...any) -> (), exclusive: boolean?)
	return function(player: Player, ...)
		if not cool(player, kind) then
			if exclusive then
				done(player, kind, false)
			end
			return
		end
		if needsAccess then
			local why = accessBlocker(player) or liveGuard(player)
			if why then
				OnlineNet.Toast(player, why, "Warn")
				done(player, kind, false)
				return
			end
		end
		if not exclusive then
			local ok, err = pcall(fn, player, ...)
			if not ok then
				warn(`[ExchangeService] {kind} failed for {player.Name}: {err}`)
			end
			return
		end
		if busy[player] then
			OnlineNet.Toast(player, "The broker is still working on your last request...", "Info")
			done(player, kind, false)
			return
		end
		busy[player] = true
		local ok, err = pcall(fn, player, ...)
		busy[player] = nil
		if not ok then
			warn(`[ExchangeService] {kind} failed for {player.Name}: {err}`)
			done(player, kind, false)
		end
	end
end

local function onOpen(player: Player)
	reconcile(player)
	refresh(player)
	publish(player, true)
end

local function onState(player: Player)
	refresh(player)
	publish(player)
end

-- A sale on this or another server: refresh the seller's claim and tell them.
local function onMessage(message: any)
	if type(message) ~= "table" or message.K ~= "Sold" or typeof(message.U) ~= "number" or typeof(message.L) ~= "string" then
		return
	end
	local seller = Players:GetPlayerByUserId(message.U)
	if not seller then
		return
	end
	local claims = claimsOf(seller)
	if not claims or not claims[message.L] then
		return
	end
	local ok, rec = Store.Get(recordKey(message.L))
	if ok and rec then
		cacheRecord(seller, message.L, rec)
	elseif records[seller] and records[seller][message.L] then
		records[seller][message.L].State = "Sold"
	end
	if seller:GetAttribute("Pref_ExchangeSaleAlerts") ~= false then
		OnlineNet.Fire(seller, "ExchangeSold", { Name = tostring(message.N), Price = tonumber(message.P) })
	end
	OnlineNet.Toast(seller, `Sold on the Exchange: {tostring(message.N)} for {tonumber(message.P) or "?"} gold. Collect it at the Agora.`, "Loot")
	publish(seller)
end

local function onLoaded(player: Player)
	task.spawn(function()
		if not claimsOf(player) or busy[player] then
			return
		end
		busy[player] = true
		pcall(reconcile, player)
		pcall(refresh, player)
		busy[player] = nil
		publishMail(player)
	end)
end

----------------------------------------------------------------------------------------------------
-- Debug (Studio)
----------------------------------------------------------------------------------------------------

local SELLERS = { "Nikias", "Hatshepsut", "Kaito", "Thrasyllos", "Meritamun", "Ayame", "Phaidra", "Senbi", "Leonidas", "Hotaru" }
local PRICE_BY_RARITY = { Common = { 4, 30 }, Magic = { 25, 180 }, Rare = { 140, 1400 }, Legendary = { 2000, 24000 }, Set = { 3000, 30000 } }

local function targetOf(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		local p = Players:FindFirstChild(name)
		return if p and p:IsA("Player") then p else nil
	end
	return Players:GetPlayers()[1]
end

local function seedOne(rng: Random, level: number): any?
	local now = os.time()
	local seller = rng:NextInteger(1, #SELLERS)
	local hours = Exchange.Durations[rng:NextInteger(1, #Exchange.Durations)]
	local rec: any = {
		Id = newId(),
		Seller = -seller,
		SellerName = SELLERS[seller],
		Hours = hours,
		Created = now - rng:NextInteger(0, 3600 * 6),
		State = "Active",
		SellerDone = true, -- a fake seller never collects: the record can go once the buyer has
	}
	rec.Expires = rec.Created + hours * 3600
	local roll = rng:NextNumber()
	if roll < 0.7 then
		local itemLevel = math.clamp(level + rng:NextInteger(-6, 6), 1, 80)
		local minRarity = if rng:NextNumber() < 0.35 then "Rare" elseif rng:NextNumber() < 0.5 then "Magic" else nil
		local ok, item = call(getItemService(), "RollDrop", itemLevel, { MinRarity = minRarity })
		if not ok or type(item) ~= "table" or Exchange.IsBound(item) then
			return nil
		end
		local band = PRICE_BY_RARITY[item.Rarity] or PRICE_BY_RARITY.Common
		rec.Kind = "Item"
		rec.Item = item
		rec.Level = item.ItemLevel
		rec.Price = math.floor(rng:NextInteger(band[1], band[2]) * (1 + item.ItemLevel / 25))
	else
		local pool = {}
		local defs = if roll < 0.9 then Professions.Materials else Professions.Consumables
		for id in defs do
			table.insert(pool, id)
		end
		table.sort(pool)
		local id = pool[rng:NextInteger(1, #pool)]
		local def = defs[id]
		rec.Kind = if roll < 0.9 then "Material" else "Consumable"
		rec.StackId = id
		rec.Count = rng:NextInteger(1, if rec.Kind == "Material" then 40 else 8)
		rec.Level = def.Tier or 1
		rec.Price = math.max(math.floor((def.Price or 12) * rec.Count * rng:NextNumber(0.9, 2.6)), 1)
	end
	rec.Price = math.clamp(rec.Price, Exchange.MinPrice, Exchange.MaxPrice)
	rec.Deposit = Exchange.Deposit(rec.Price, hours)
	return rec
end

local function registerDebug()
	local training = getTraining()
	if not (training and type(training.RegisterDebugCommand) == "function") then
		return
	end
	-- MarketSeed(count?, playerName?): fake sellers list `count` (default 40) items / stacks around the player's level,
	-- with a few past sales for the price history
	training.RegisterDebugCommand("MarketSeed", function(count: any, name: any)
		local target = targetOf(name)
		local level = if target then tonumber(target:GetAttribute("OnlineLevel")) or 10 else 10
		local rng = Random.new()
		local made = 0
		for _ = 1, math.clamp(tonumber(count) or 40, 1, 400) do
			local rec = seedOne(rng, level)
			if rec then
				local ok = Store.Update(recordKey(rec.Id), function()
					return rec
				end)
				if ok and Store.IndexSet(Exchange.CategoryOf(rec), rec.Id, summarize(rec), rec.Price, rec.Expires - os.time()) then
					made += 1
					if rng:NextNumber() < 0.5 then
						local unit = Exchange.UnitPrice(rec)
						Store.Update("h_" .. Exchange.HistoryKey(rec), function(old)
							local sales = if type(old) == "table" and type(old.S) == "table" then old.S else {}
							for i = 1, rng:NextInteger(3, 9) do
								table.insert(sales, { P = math.floor(unit * rng:NextNumber(0.6, 1.3) * 100) / 100, N = rec.Count or 1, T = os.time() - (12 - i) * 3600 })
							end
							while #sales > Exchange.HistorySize do
								table.remove(sales, 1)
							end
							return { S = sales }
						end)
					end
				end
			end
		end
		invalidate()
		table.clear(historyCache)
		log(`seeded {made} listings`)
		return `seeded {made} listings ({Store.Kind})`
	end)
	training.RegisterDebugCommand("MarketList", function()
		local lines = {}
		local total = 0
		for _, category in Exchange.IndexCategories do
			local ok, rows = Store.IndexAll(category, MAX_PER_CATEGORY)
			if ok and #rows > 0 then
				total += #rows
				local first = rows[1]
				table.insert(lines, `{category}: {#rows} (cheapest {Exchange.NameOf(first)} {first.Price}g by {first.SellerName})`)
			end
		end
		table.insert(lines, 1, `{total} listings ({Store.Kind})`)
		return table.concat(lines, "\n")
	end)
	-- MarketExpire(playerName? | "all"): the player's active listings (or, memory backend, every one) expire now
	training.RegisterDebugCommand("MarketExpire", function(name: any)
		local ids = {}
		if name == "all" and not LIVE then
			for key, rec in Store.MemoryRecords() do
				if string.sub(key, 1, 2) == "l_" and type(rec) == "table" and rec.State == "Active" then
					table.insert(ids, rec.Id)
				end
			end
		else
			local target = targetOf(name)
			for id, claim in (target and claimsOf(target)) or {} do
				if claim.R == "S" then
					table.insert(ids, id)
				end
			end
		end
		local n = 0
		for _, id in ids do
			local ok, written = Store.Update(recordKey(id), function(current)
				if type(current) == "table" and current.State == "Active" then
					current.Expires = os.time() - 1
					return current
				end
				return nil
			end)
			if ok and written then
				n += 1
				Store.IndexRemove(Exchange.CategoryOf(written), id)
			end
		end
		invalidate()
		for _, p in Players:GetPlayers() do
			task.spawn(onState, p)
		end
		return `expired {n} listings`
	end)
	-- MarketClear(): every active listing is cancelled (real sellers get their items back through the mailbox; fake
	-- sellers' records are deleted) and the index emptied
	training.RegisterDebugCommand("MarketClear", function()
		local n = 0
		if not LIVE then
			for key, rec in table.clone(Store.MemoryRecords()) do
				if string.sub(key, 1, 2) == "l_" and type(rec) == "table" and rec.State == "Active" then
					if (tonumber(rec.Seller) or 0) < 0 then
						Store.Remove(key)
					else
						Store.Update(key, function(current)
							current.State = "Cancelled"
							return current
						end)
					end
					n += 1
				end
			end
		else
			for _, category in Exchange.IndexCategories do
				local ok, rows = Store.IndexAll(category, 2000)
				for _, row in (ok and rows) or {} do
					Store.Update(recordKey(row.Id), function(current)
						if type(current) == "table" and current.State == "Active" then
							current.State = "Cancelled"
							return current
						end
						return nil
					end)
					n += 1
				end
			end
		end
		Store.IndexClear(Exchange.IndexCategories)
		invalidate()
		for _, p in Players:GetPlayers() do
			task.spawn(onState, p)
		end
		return `cleared {n} listings`
	end)
	-- MarketBotBuy(playerName?): a fake buyer buys the player's cheapest active listing (the seller's side of a sale)
	training.RegisterDebugCommand("MarketBotBuy", function(name: any)
		local target = targetOf(name)
		if not target then
			return "no player"
		end
		refresh(target)
		local best, bestRec = nil, nil
		for id, claim in claimsOf(target) or {} do
			local rec = (records[target] or {})[id]
			if claim.R == "S" and rec and stateOf(claim, rec) == "Active" and (not bestRec or rec.Price < bestRec.Price) then
				best, bestRec = id, rec
			end
		end
		if not best then
			return "no active listing"
		end
		local ok, written = Store.Update(recordKey(best), function(current)
			if type(current) == "table" and current.State == "Active" then
				current.State = "Sold"
				current.Buyer = -99
				current.BuyerName = "Agora Bot"
				current.BuyKey = "bot"
				current.SoldAt = os.time()
				current.BuyerDone = true
				return current
			end
			return nil
		end)
		if not (ok and written) then
			return "couldn't buy"
		end
		Store.IndexRemove(Exchange.CategoryOf(written), best)
		invalidate()
		appendHistory(written)
		Store.Publish({ K = "Sold", U = written.Seller, L = best, P = written.Price, N = Exchange.NameOf(written) })
		return `bot bought {Exchange.NameOf(written)} for {written.Price}`
	end)
	training.RegisterDebugCommand("MarketGold", function(amount: any, name: any)
		local target = targetOf(name)
		local inv = getInventory()
		if not (target and inv) then
			return "no player"
		end
		inv.AddGold(target, math.clamp(tonumber(amount) or 100000, 0, 1e9))
		local profile = profileOf(target)
		return `gold: {profile and profile.Gold}`
	end)
	training.RegisterDebugCommand("MarketState", function(name: any)
		local target = targetOf(name)
		if not target then
			return "no player"
		end
		local lines = {}
		for id, claim in claimsOf(target) or {} do
			local rec = (records[target] or {})[id] or nil
			table.insert(lines, `{claim.R} {id} {stateOf(claim, rec)}{if claimable(claim, rec) then " (mail)" else ""} {rec and Exchange.NameOf(rec) or ""} {rec and rec.Price or ""}`)
		end
		local profile = profileOf(target)
		table.insert(lines, 1, `{target.Name}: gold {profile and profile.Gold}, active {activeCount(target)}, mail {mailCount(target)}, backend {Store.Kind}`)
		return table.concat(lines, "\n")
	end)
	training.RegisterDebugCommand("MarketLog", function()
		return table.concat(journal, "\n")
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function ExchangeService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()
	OnlineNet.On("ExchangeOpen", guarded("Open", true, onOpen, true))
	OnlineNet.On("ExchangeState", guarded("State", false, onState))
	OnlineNet.On("ExchangeSearch", guarded("Search", true, search))
	OnlineNet.On("ExchangeHistory", guarded("History", false, sendHistory))
	OnlineNet.On("ExchangeQuote", guarded("Quote", false, quote))
	OnlineNet.On("ExchangeSell", guarded("Sell", true, sell, true))
	OnlineNet.On("ExchangeBuy", guarded("Buy", true, buy, true))
	OnlineNet.On("ExchangeCancel", guarded("Cancel", true, cancel, true))
	OnlineNet.On("ExchangeCollect", guarded("Collect", true, collect, true))
	Store.Subscribe(onMessage)

	local ps = getProfileService()
	if ps and ps.Loaded then
		ps.Loaded:Connect(onLoaded)
		for _, player in Players:GetPlayers() do
			if ps.IsLoaded(player) then
				onLoaded(player)
			end
		end
	end
	Players.PlayerRemoving:Connect(function(player)
		busy[player] = nil
		lastAction[player] = nil
		records[player] = nil
	end)
	-- pending claims (a write that failed) are retried every minute
	task.spawn(function()
		while true do
			task.wait(RECONCILE_EVERY)
			for _, player in Players:GetPlayers() do
				local claims = claimsOf(player)
				local pending = false
				for _, claim in claims or {} do
					pending = pending or claim.P == true
				end
				if pending and not busy[player] then
					busy[player] = true
					pcall(reconcile, player)
					busy[player] = nil
					publish(player)
				end
			end
		end
	end)
	registerDebug()
	log(`started ({Store.Kind} backend)`)
end

return ExchangeService
